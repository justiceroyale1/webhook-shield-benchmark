import { queryParams, type RouteQueryOptions, type RouteDefinition, type RouteFormDefinition, applyUrlDefaults } from './../../../../wayfinder'
/**
* @see \App\Http\Controllers\BaselineWebhookController::__invoke
* @see app/Http/Controllers/BaselineWebhookController.php:11
* @route '/webhooks/baseline/{source}'
*/
const BaselineWebhookController = (args: { source: string | number } | [source: string | number ] | string | number, options?: RouteQueryOptions): RouteDefinition<'post'> => ({
    url: BaselineWebhookController.url(args, options),
    method: 'post',
})

BaselineWebhookController.definition = {
    methods: ["post"],
    url: '/webhooks/baseline/{source}',
} satisfies RouteDefinition<["post"]>

/**
* @see \App\Http\Controllers\BaselineWebhookController::__invoke
* @see app/Http/Controllers/BaselineWebhookController.php:11
* @route '/webhooks/baseline/{source}'
*/
BaselineWebhookController.url = (args: { source: string | number } | [source: string | number ] | string | number, options?: RouteQueryOptions) => {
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

    return BaselineWebhookController.definition.url
            .replace('{source}', parsedArgs.source.toString())
            .replace(/\/+$/, '') + queryParams(options)
}

/**
* @see \App\Http\Controllers\BaselineWebhookController::__invoke
* @see app/Http/Controllers/BaselineWebhookController.php:11
* @route '/webhooks/baseline/{source}'
*/
BaselineWebhookController.post = (args: { source: string | number } | [source: string | number ] | string | number, options?: RouteQueryOptions): RouteDefinition<'post'> => ({
    url: BaselineWebhookController.url(args, options),
    method: 'post',
})

/**
* @see \App\Http\Controllers\BaselineWebhookController::__invoke
* @see app/Http/Controllers/BaselineWebhookController.php:11
* @route '/webhooks/baseline/{source}'
*/
const BaselineWebhookControllerForm = (args: { source: string | number } | [source: string | number ] | string | number, options?: RouteQueryOptions): RouteFormDefinition<'post'> => ({
    action: BaselineWebhookController.url(args, options),
    method: 'post',
})

/**
* @see \App\Http\Controllers\BaselineWebhookController::__invoke
* @see app/Http/Controllers/BaselineWebhookController.php:11
* @route '/webhooks/baseline/{source}'
*/
BaselineWebhookControllerForm.post = (args: { source: string | number } | [source: string | number ] | string | number, options?: RouteQueryOptions): RouteFormDefinition<'post'> => ({
    action: BaselineWebhookController.url(args, options),
    method: 'post',
})

BaselineWebhookController.form = BaselineWebhookControllerForm

export default BaselineWebhookController