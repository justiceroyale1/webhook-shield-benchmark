import http from 'k6/http';
import crypto from 'k6/crypto';
import { check } from 'k6';
import { Counter } from 'k6/metrics';

// CLI Switches
const MODE = __ENV.MODE || 'shield';           // 'baseline' | 'shield'
const SOURCE = __ENV.SOURCE || 'stripe';       // 'stripe' | 'github' | 'shopify'
const SCENARIO = __ENV.SCENARIO || 'spike';    // 'spike' | 'duplicate_storm' | 'mixed_traffic'
const BASE_URL = __ENV.BASE_URL || 'http://127.0.0.1';

const SECRETS = {
    stripe: __ENV.STRIPE_SECRET || 'whsec_test_secret',
    github: __ENV.GITHUB_SECRET || 'gh_test_secret',
    shopify: __ENV.SHOPIFY_SECRET || 'shpss_test_secret',
};

// Custom metrics separating Baseline 200 OKs from Shield 202 Accepted & 200 Duplicate hits
const baselineAccepted = new Counter('baseline_accepted_200');
const acceptedEvents = new Counter('webhook_accepted_202');
const duplicateEvents = new Counter('webhook_duplicate_200');
const temporaryFailures = new Counter('webhook_temp_failure_503');
const rejectedOrDropped = new Counter('webhook_dropped_other');
const timeoutErrors = new Counter('webhook_timeout_errors');
const slowReplies = new Counter('webhook_over_5s'); // Shopify stops waiting after 5 seconds

const SCENARIOS = {
    // Variant A: Massive burst (~4,824 requests) pushing full queuing & backpressure onto the server
    spike: {
        webhook_load: {
            executor: 'ramping-arrival-rate',
            startRate: 10,
            timeUnit: '1s',
            preAllocatedVUs: 2000,
            maxVUs: 2500,
            gracefulStop: '45s',
            stages: [
                { target: 20, duration: '10s' },
                { target: 250, duration: '25s' },
                { target: 10, duration: '10s' },
            ],
        },
    },

    // Variant B: Concurrent duplicate retries (3,000 requests across 20 colliding IDs)
    duplicate_storm: {
        webhook_load: {
            executor: 'constant-arrival-rate',
            rate: 150,
            timeUnit: '1s',
            duration: '20s',
            preAllocatedVUs: 1500,
            maxVUs: 2000,
            gracefulStop: '30s',
        },
    },

    // Variant C: Webhook DDoS spike + normal SaaS user traffic simultaneously
    mixed_traffic: {
        webhook_load: {
            executor: 'ramping-arrival-rate',
            startRate: 10,
            timeUnit: '1s',
            preAllocatedVUs: 1500,
            maxVUs: 2000,
            gracefulStop: '45s',
            stages: [
                { target: 200, duration: '30s' },
                { target: 10, duration: '10s' },
            ],
        },
        normal_users: {
            executor: 'constant-arrival-rate',
            exec: 'hitNormalAppRoute',
            rate: 15,
            timeUnit: '1s',
            duration: '40s',
            preAllocatedVUs: 150,
            maxVUs: 200,
        },
    },
};

export const options = {
    scenarios: SCENARIOS[SCENARIO] || SCENARIOS.spike,
};

function buildSignedRequest(eventId) {
    const timestamp = Math.floor(Date.now() / 1000);

    if (SOURCE === 'stripe') {
        const payload = JSON.stringify({
            id: eventId,
            type: 'invoice.payment_succeeded',
            created: timestamp,
            data: { object: { amount: 4900, currency: 'usd' } },
        });
        const sig = crypto.hmac('sha256', SECRETS.stripe, `${timestamp}.${payload}`, 'hex');
        return {
            payload,
            headers: {
                'Content-Type': 'application/json',
                'Stripe-Signature': `t=${timestamp},v1=${sig}`,
                'X-Stripe-Event-Type': 'invoice.payment_succeeded',
            },
        };
    }

    if (SOURCE === 'github') {
        const payload = JSON.stringify({ action: 'opened', number: 42, delivery_id: eventId });
        const sig = crypto.hmac('sha256', SECRETS.github, payload, 'hex');
        return {
            payload,
            headers: {
                'Content-Type': 'application/json',
                'X-Hub-Signature-256': `sha256=${sig}`,
                'X-GitHub-Event': 'pull_request',
                'X-GitHub-Delivery': eventId,
            },
        };
    }

    if (SOURCE === 'shopify') {
        const payload = JSON.stringify({ id: eventId, total_price: '99.00' });
        const sig = crypto.hmac('sha256', SECRETS.shopify, payload, 'base64');
        return {
            payload,
            headers: {
                'Content-Type': 'application/json',
                'X-Shopify-Hmac-Sha256': sig,
                'X-Shopify-Topic': 'orders/create',
                'X-Shopify-Webhook-Id': eventId,
            },
        };
    }
}

export default function () {
    // Reuse only 20 unique IDs in duplicate_storm to trigger AtomicIngestionLock & race conditions
    const eventId =
        SCENARIO === 'duplicate_storm'
            ? `evt_collision_${__ITER % 20}`
            : `evt_${SOURCE}_${__VU}_${__ITER}_${Date.now()}`;

    const { payload, headers } = buildSignedRequest(eventId);

    // Route directly to your package's ingestion controller or the baseline route
    const url =
        MODE === 'shield'
            ? `${BASE_URL}/webhook-shield/ingest/${SOURCE}`
            : `${BASE_URL}/webhooks/baseline/${SOURCE}`;

    const res = http.post(url, payload, { headers, timeout: '30s' });

    if (res.timings.duration > 5000) {
        slowReplies.add(1);
    }

    if (MODE === 'baseline' && res.status === 200) {
        baselineAccepted.add(1);
    } else if (MODE === 'shield' && res.status === 202) {
        acceptedEvents.add(1);
    } else if (MODE === 'shield' && res.status === 200) {
        duplicateEvents.add(1);
    } else if (res.status === 0) {
        timeoutErrors.add(1);
    } else if (res.status === 503) {
        temporaryFailures.add(1);
    } else {
        rejectedOrDropped.add(1);
    }

    check(res, {
        'handled cleanly (200 or 202)': (r) => r.status === 200 || r.status === 202,
        'fast ingestion (< 250ms)': (r) => r.timings.duration < 250,
    });
}

export function hitNormalAppRoute() {
    const res = http.get(`${BASE_URL}/up`, { timeout: '10s' });

    if (res.status !== 200) {
        rejectedOrDropped.add(1);
    }

    check(res, {
        'app responsive (200)': (r) => r.status === 200,
        'user latency < 300ms': (r) => r.timings.duration < 300,
    });
}

// Prints one name=value line per figure, and saves the same lines if SUMMARY_FILE is set
export function handleSummary(data) {
    const count = (name) => data.metrics[name]?.values.count ?? 0;
    const duration = data.metrics.http_req_duration?.values ?? {};
    const checks = (data.root_group.checks || []).map((c) => `check "${c.name}"=${c.passes} of ${c.passes + c.fails}`);

    const lines = [
        `sent=${count('http_reqs')}`,
        `not_sent_by_k6=${count('dropped_iterations')}`,
        `accepted=${count('webhook_accepted_202') + count('baseline_accepted_200')}`,
        `duplicates=${count('webhook_duplicate_200')}`,
        `timed_out=${count('webhook_timeout_errors')}`,
        `status_503=${count('webhook_temp_failure_503')}`,
        `other_errors=${count('webhook_dropped_other')}`,
        `over_5s=${count('webhook_over_5s')}`,
        `p50_ms=${Math.round(duration.med ?? 0)}`,
        `p90_ms=${Math.round(duration['p(90)'] ?? 0)}`,
        `p95_ms=${Math.round(duration['p(95)'] ?? 0)}`,
        ...checks,
    ].join('\n');

    const output = { stdout: `\n${lines}\n` };
    if (__ENV.SUMMARY_FILE) {
        output[__ENV.SUMMARY_FILE] = `${lines}\n`;
    }

    return output;
}
