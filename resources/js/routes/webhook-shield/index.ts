import { queryParams, type RouteQueryOptions, type RouteDefinition, type RouteFormDefinition, applyUrlDefaults } from './../../wayfinder'
import dashboard from './dashboard'
/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookIngestionController::__invoke
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookIngestionController.php:19
* @route '/webhook-shield/ingest/{source}'
*/
export const ingest = (args: { source: string | number } | [source: string | number ] | string | number, options?: RouteQueryOptions): RouteDefinition<'post'> => ({
    url: ingest.url(args, options),
    method: 'post',
})

ingest.definition = {
    methods: ["post"],
    url: '/webhook-shield/ingest/{source}',
} satisfies RouteDefinition<["post"]>

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookIngestionController::__invoke
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookIngestionController.php:19
* @route '/webhook-shield/ingest/{source}'
*/
ingest.url = (args: { source: string | number } | [source: string | number ] | string | number, options?: RouteQueryOptions) => {
    if (typeof args === 'string' || typeof args === 'number') {
        args = { source: args }
    }

    if (Array.isArray(args)) {
        args = {
            source: args[0],
        }
    }

    args = applyUrlDefaults(args)

    const parsedArgs = {
        source: args.source,
    }

    return ingest.definition.url
            .replace('{source}', parsedArgs.source.toString())
            .replace(/\/+$/, '') + queryParams(options)
}

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookIngestionController::__invoke
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookIngestionController.php:19
* @route '/webhook-shield/ingest/{source}'
*/
ingest.post = (args: { source: string | number } | [source: string | number ] | string | number, options?: RouteQueryOptions): RouteDefinition<'post'> => ({
    url: ingest.url(args, options),
    method: 'post',
})

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookIngestionController::__invoke
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookIngestionController.php:19
* @route '/webhook-shield/ingest/{source}'
*/
const ingestForm = (args: { source: string | number } | [source: string | number ] | string | number, options?: RouteQueryOptions): RouteFormDefinition<'post'> => ({
    action: ingest.url(args, options),
    method: 'post',
})

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookIngestionController::__invoke
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookIngestionController.php:19
* @route '/webhook-shield/ingest/{source}'
*/
ingestForm.post = (args: { source: string | number } | [source: string | number ] | string | number, options?: RouteQueryOptions): RouteFormDefinition<'post'> => ({
    action: ingest.url(args, options),
    method: 'post',
})

ingest.form = ingestForm

const webhookShield = {
    ingest: Object.assign(ingest, ingest),
    dashboard: Object.assign(dashboard, dashboard),
}

export default webhookShield