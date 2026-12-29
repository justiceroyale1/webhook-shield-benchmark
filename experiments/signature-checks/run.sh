#!/usr/bin/env bash

EXPERIMENT="signature-checks"
source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

RUN_ID="$(date +%s)"

GITHUB_SECRET="${GITHUB_WEBHOOK_SECRET:-gh_test_secret}"
SHOPIFY_SECRET="${SHOPIFY_WEBHOOK_SECRET:-shpss_test_secret}"
WRONG_SECRET="not-the-real-secret"

# The setup being tested: redis or database.
SETUP=""

# ---------------------------------------------------------
# Helpers
# ---------------------------------------------------------

secret_for() {
    case "$1" in
        stripe) echo "$STRIPE_SECRET" ;;
        github) echo "$GITHUB_SECRET" ;;
        shopify) echo "$SHOPIFY_SECRET" ;;
    esac
}

# Prints the signature header that a provider would send with a body.
#   signature_header <provider> <body> <secret> [time signed, for Stripe]
signature_header() {
    local provider="$1"
    local body="$2"
    local secret="$3"
    local signed_at="${4:-$(date +%s)}"

    case "$provider" in
        stripe)
            printf 'Stripe-Signature: t=%s,v1=%s' "$signed_at" "$(hex_hmac "${signed_at}.${body}" "$secret")"
            ;;
        github)
            printf 'X-Hub-Signature-256: sha256=%s' "$(hex_hmac "$body" "$secret")"
            ;;
        shopify)
            printf 'X-Shopify-Hmac-Sha256: %s' "$(
                printf '%s' "$body" | openssl dgst -sha256 -hmac "$secret" -binary | openssl base64 -A
            )"
            ;;
    esac
}

hex_hmac() {
    printf '%s' "$1" | openssl dgst -sha256 -hmac "$2" | sed 's/^.*= *//'
}

# Sends a body the way the provider does, with the event's ID where that
# provider puts it. Leave out the signature header to send none.
#   send_to <provider> <scenario> <event> <body> [signature header]
send_to() {
    local provider="$1"
    local name="$2"
    local event="$3"
    local body="$4"
    local headers=()

    case "$provider" in
        github) headers=(-H "X-GitHub-Delivery: $event" -H 'X-GitHub-Event: push') ;;
        shopify) headers=(-H "X-Shopify-Webhook-Id: $event" -H 'X-Shopify-Topic: orders/paid') ;;
    esac

    if (($# > 4)); then
        headers+=(-H "$5")
    fi

    post_json "$name" "/webhook-shield/ingest/$provider" "$body" "${headers[@]}"
}

# Prints how many copies of an event are stored, in Redis or in the database.
times_stored() {
    local provider="$1"
    local event="$2"
    local key

    if [[ "$SETUP" == database ]]; then
        db_query "SELECT COUNT(*) FROM webhook_shield_events WHERE source = '$provider' AND idempotency_key = '$event';"
        return 0
    fi

    key=$(redis_command --raw --scan --pattern "*{${provider}}:stream" | head -n 1 || true)

    if [[ -z "$key" ]]; then
        echo 0
    else
        # The ID is on a line of its own, after the name of its field.
        redis_command --raw XREVRANGE "$key" + - COUNT 200 | grep -cxF "$event" || true
    fi
}

#   check_message <scenario> <provider> <event> <explanation> <expected status> <expected copies> <body> [signature header]
check_message() {
    local name="$1"
    local provider="$2"
    local event="$3"
    local before status redis
    shift 3

    if [[ "$SETUP" == database ]]; then redis=stopped; else redis=running; fi

    before=$(times_stored "$provider" "$event")
    status=$(send_to "$provider" "$name" "$event" "${@:4}")

    check "$name" "$1" \
        "HTTP=$2 STORED_BEFORE=0 STORED_AFTER=$3 REDIS=$redis" \
        "HTTP=$status STORED_BEFORE=$before STORED_AFTER=$(times_stored "$provider" "$event") REDIS=$(service_state redis)"
}

# ---------------------------------------------------------
# Scenarios
# ---------------------------------------------------------

# The checks that apply to every provider.
#   test_provider <letter> <provider>
test_provider() {
    local letter="$1"
    local provider="$2"
    local secret name event body changed respaced signature
    secret=$(secret_for "$provider")

    log "${letter}: Sending messages that claim to be from $provider..."

    name="${letter}-${provider}-genuine"
    event="evt_${RUN_ID}_${letter}_${provider}_genuine"
    body="{\"id\": \"${event}\", \"type\": \"invoice.paid\", \"amount\": 5000}"
    check_message "$name" "$provider" "$event" "Genuine message accepted and stored" 202 1 \
        "$body" "$(signature_header "$provider" "$body" "$secret")"

    name="${letter}-${provider}-wrong-secret"
    event="evt_${RUN_ID}_${letter}_${provider}_forged"
    body="{\"id\": \"${event}\", \"type\": \"invoice.paid\", \"amount\": 5000}"
    check_message "$name" "$provider" "$event" "Message signed with the wrong secret refused" 401 0 \
        "$body" "$(signature_header "$provider" "$body" "$WRONG_SECRET")"

    name="${letter}-${provider}-no-signature"
    event="evt_${RUN_ID}_${letter}_${provider}_unsigned"
    body="{\"id\": \"${event}\", \"type\": \"invoice.paid\", \"amount\": 5000}"
    check_message "$name" "$provider" "$event" "Message with no signature refused" 401 0 "$body"

    name="${letter}-${provider}-changed"
    event="evt_${RUN_ID}_${letter}_${provider}_changed"
    body="{\"id\": \"${event}\", \"type\": \"invoice.paid\", \"amount\": 5000}"
    changed="${body/5000/9000}"
    signature=$(signature_header "$provider" "$body" "$secret")
    check_message "$name" "$provider" "$event" "Message changed after it was signed refused" 401 0 \
        "$changed" "$signature"

    # The same data without the spaces, as PHP writes it after json_decode()
    # and json_encode().
    name="${letter}-${provider}-re-encoded"
    event="evt_${RUN_ID}_${letter}_${provider}_reencoded"
    body="{\"id\": \"${event}\", \"type\": \"invoice.paid\", \"amount\": 5000}"
    respaced="${body// /}"
    signature=$(signature_header "$provider" "$body" "$secret")
    check_message "$name" "$provider" "$event" "Message with the same data but different spacing refused" 401 0 \
        "$respaced" "$signature"
}

# Only Stripe signs the time as well.
test_stripe_time() {
    local letter="$1"
    local now name event body
    now=$(date +%s)

    name="${letter}-stripe-4-minutes-old"
    event="evt_${RUN_ID}_${letter}_stripe_recent"
    body="{\"id\": \"${event}\", \"type\": \"invoice.paid\", \"amount\": 5000}"
    check_message "$name" stripe "$event" "Message signed 4 minutes ago accepted" 202 1 \
        "$body" "$(signature_header stripe "$body" "$STRIPE_SECRET" $((now - 240)))"

    name="${letter}-stripe-10-minutes-old"
    event="evt_${RUN_ID}_${letter}_stripe_old"
    body="{\"id\": \"${event}\", \"type\": \"invoice.paid\", \"amount\": 5000}"
    check_message "$name" stripe "$event" "Message signed 10 minutes ago refused" 401 0 \
        "$body" "$(signature_header stripe "$body" "$STRIPE_SECRET" $((now - 600)))"
}

test_setup() {
    local provider

    for provider in stripe github shopify; do
        test_provider "$1" "$provider"
    done

    test_stripe_time "$1"
}

# ---------------------------------------------------------
# Run
# ---------------------------------------------------------

main() {
    echo "Target:   ${BASE_URL}/webhook-shield/ingest/{stripe,github,shopify}"
    echo "Evidence: $PROOF_DIR"
    echo

    enable_cleanup
    start_environment

    log "PART 1: Webhook Shield stores webhooks in Redis"
    SETUP=redis
    test_setup R

    log "PART 2: Webhook Shield stores webhooks in PostgreSQL, with Redis stopped"
    SETUP=database
    use_database_without_redis
    test_setup D

    finish 34 || return 1

    echo
    echo "ALL 34 CHECKS PASSED."
    echo "Conclusion: Webhook Shield stored only the messages with a valid signature."
}

main "$@"
