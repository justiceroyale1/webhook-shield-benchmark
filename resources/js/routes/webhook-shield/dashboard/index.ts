import { queryParams, type RouteQueryOptions, type RouteDefinition, type RouteFormDefinition } from './../../../wayfinder'
import events735790 from './events'
/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::overview
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:26
* @route '/webhook-shield'
*/
export const overview = (options?: RouteQueryOptions): RouteDefinition<'get'> => ({
    url: overview.url(options),
    method: 'get',
})

overview.definition = {
    methods: ["get","head"],
    url: '/webhook-shield',
} satisfies RouteDefinition<["get","head"]>

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::overview
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:26
* @route '/webhook-shield'
*/
overview.url = (options?: RouteQueryOptions) => {
    return overview.definition.url + queryParams(options)
}

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::overview
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:26
* @route '/webhook-shield'
*/
overview.get = (options?: RouteQueryOptions): RouteDefinition<'get'> => ({
    url: overview.url(options),
    method: 'get',
})

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::overview
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:26
* @route '/webhook-shield'
*/
overview.head = (options?: RouteQueryOptions): RouteDefinition<'head'> => ({
    url: overview.url(options),
    method: 'head',
})

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::overview
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:26
* @route '/webhook-shield'
*/
const overviewForm = (options?: RouteQueryOptions): RouteFormDefinition<'get'> => ({
    action: overview.url(options),
    method: 'get',
})

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::overview
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:26
* @route '/webhook-shield'
*/
overviewForm.get = (options?: RouteQueryOptions): RouteFormDefinition<'get'> => ({
    action: overview.url(options),
    method: 'get',
})

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::overview
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:26
* @route '/webhook-shield'
*/
overviewForm.head = (options?: RouteQueryOptions): RouteFormDefinition<'get'> => ({
    action: overview.url({
        [options?.mergeQuery ? 'mergeQuery' : 'query']: {
            _method: 'HEAD',
            ...(options?.query ?? options?.mergeQuery ?? {}),
        }
    }),
    method: 'get',
})

overview.form = overviewForm

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::events
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:33
* @route '/webhook-shield/events'
*/
export const events = (options?: RouteQueryOptions): RouteDefinition<'get'> => ({
    url: events.url(options),
    method: 'get',
})

events.definition = {
    methods: ["get","head"],
    url: '/webhook-shield/events',
} satisfies RouteDefinition<["get","head"]>

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::events
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:33
* @route '/webhook-shield/events'
*/
events.url = (options?: RouteQueryOptions) => {
    return events.definition.url + queryParams(options)
}

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::events
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:33
* @route '/webhook-shield/events'
*/
events.get = (options?: RouteQueryOptions): RouteDefinition<'get'> => ({
    url: events.url(options),
    method: 'get',
})

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::events
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:33
* @route '/webhook-shield/events'
*/
events.head = (options?: RouteQueryOptions): RouteDefinition<'head'> => ({
    url: events.url(options),
    method: 'head',
})

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::events
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:33
* @route '/webhook-shield/events'
*/
const eventsForm = (options?: RouteQueryOptions): RouteFormDefinition<'get'> => ({
    action: events.url(options),
    method: 'get',
})

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::events
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:33
* @route '/webhook-shield/events'
*/
eventsForm.get = (options?: RouteQueryOptions): RouteFormDefinition<'get'> => ({
    action: events.url(options),
    method: 'get',
})

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::events
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:33
* @route '/webhook-shield/events'
*/
eventsForm.head = (options?: RouteQueryOptions): RouteFormDefinition<'get'> => ({
    action: events.url({
        [options?.mergeQuery ? 'mergeQuery' : 'query']: {
            _method: 'HEAD',
            ...(options?.query ?? options?.mergeQuery ?? {}),
        }
    }),
    method: 'get',
})

events.form = eventsForm

const dashboard = {
    overview: Object.assign(overview, overview),
    events: Object.assign(events, events735790),
}

export default dashboard