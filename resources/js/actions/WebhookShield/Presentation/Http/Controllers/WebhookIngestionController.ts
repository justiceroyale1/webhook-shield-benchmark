import { queryParams, type RouteQueryOptions, type RouteDefinition, type RouteFormDefinition, applyUrlDefaults } from './../../../../../wayfinder'
/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookIngestionController::__invoke
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookIngestionController.php:19
* @route '/webhook-shield/ingest/{source}'
*/
const WebhookIngestionController = (args: { source: string | number } | [source: string | number ] | string | number, options?: RouteQueryOptions): RouteDefinition<'post'> => ({
    url: WebhookIngestionController.url(args, options),
    method: 'post',
})

WebhookIngestionController.definition = {
    methods: ["post"],
    url: '/webhook-shield/ingest/{source}',
} satisfies RouteDefinition<["post"]>

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookIngestionController::__invoke
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookIngestionController.php:19
* @route '/webhook-shield/ingest/{source}'
*/
WebhookIngestionController.url = (args: { source: string | number } | [source: string | number ] | string | number, options?: RouteQueryOptions) => {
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

    return WebhookIngestionController.definition.url
            .replace('{source}', parsedArgs.source.toString())
            .replace(/\/+$/, '') + queryParams(options)
}

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookIngestionController::__invoke
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookIngestionController.php:19
* @route '/webhook-shield/ingest/{source}'
*/
WebhookIngestionController.post = (args: { source: string | number } | [source: string | number ] | string | number, options?: RouteQueryOptions): RouteDefinition<'post'> => ({
    url: WebhookIngestionController.url(args, options),
    method: 'post',
})

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookIngestionController::__invoke
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookIngestionController.php:19
* @route '/webhook-shield/ingest/{source}'
*/
const WebhookIngestionControllerForm = (args: { source: string | number } | [source: string | number ] | string | number, options?: RouteQueryOptions): RouteFormDefinition<'post'> => ({
    action: WebhookIngestionController.url(args, options),
    method: 'post',
})

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookIngestionController::__invoke
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookIngestionController.php:19
* @route '/webhook-shield/ingest/{source}'
*/
WebhookIngestionControllerForm.post = (args: { source: string | number } | [source: string | number ] | string | number, options?: RouteQueryOptions): RouteFormDefinition<'post'> => ({
    action: WebhookIngestionController.url(args, options),
    method: 'post',
})

WebhookIngestionController.form = WebhookIngestionControllerForm

export default WebhookIngestionController