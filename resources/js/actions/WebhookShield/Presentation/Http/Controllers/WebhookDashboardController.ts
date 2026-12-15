import { queryParams, type RouteQueryOptions, type RouteDefinition, type RouteFormDefinition, applyUrlDefaults } from './../../../../../wayfinder'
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

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::event
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:42
* @route '/webhook-shield/events/{event}'
*/
export const event = (args: { event: string | number | { id: string | number } } | [event: string | number | { id: string | number } ] | string | number | { id: string | number }, options?: RouteQueryOptions): RouteDefinition<'get'> => ({
    url: event.url(args, options),
    method: 'get',
})

event.definition = {
    methods: ["get","head"],
    url: '/webhook-shield/events/{event}',
} satisfies RouteDefinition<["get","head"]>

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::event
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:42
* @route '/webhook-shield/events/{event}'
*/
event.url = (args: { event: string | number | { id: string | number } } | [event: string | number | { id: string | number } ] | string | number | { id: string | number }, options?: RouteQueryOptions) => {
    if (typeof args === 'string' || typeof args === 'number') {
        args = { event: args }
    }

    if (typeof args === 'object' && !Array.isArray(args) && 'id' in args) {
        args = { event: args.id }
    }

    if (Array.isArray(args)) {
        args = {
            event: args[0],
        }
    }

    args = applyUrlDefaults(args)

    const parsedArgs = {
        event: typeof args.event === 'object'
        ? args.event.id
        : args.event,
    }

    return event.definition.url
            .replace('{event}', parsedArgs.event.toString())
            .replace(/\/+$/, '') + queryParams(options)
}

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::event
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:42
* @route '/webhook-shield/events/{event}'
*/
event.get = (args: { event: string | number | { id: string | number } } | [event: string | number | { id: string | number } ] | string | number | { id: string | number }, options?: RouteQueryOptions): RouteDefinition<'get'> => ({
    url: event.url(args, options),
    method: 'get',
})

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::event
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:42
* @route '/webhook-shield/events/{event}'
*/
event.head = (args: { event: string | number | { id: string | number } } | [event: string | number | { id: string | number } ] | string | number | { id: string | number }, options?: RouteQueryOptions): RouteDefinition<'head'> => ({
    url: event.url(args, options),
    method: 'head',
})

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::event
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:42
* @route '/webhook-shield/events/{event}'
*/
const eventForm = (args: { event: string | number | { id: string | number } } | [event: string | number | { id: string | number } ] | string | number | { id: string | number }, options?: RouteQueryOptions): RouteFormDefinition<'get'> => ({
    action: event.url(args, options),
    method: 'get',
})

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::event
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:42
* @route '/webhook-shield/events/{event}'
*/
eventForm.get = (args: { event: string | number | { id: string | number } } | [event: string | number | { id: string | number } ] | string | number | { id: string | number }, options?: RouteQueryOptions): RouteFormDefinition<'get'> => ({
    action: event.url(args, options),
    method: 'get',
})

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::event
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:42
* @route '/webhook-shield/events/{event}'
*/
eventForm.head = (args: { event: string | number | { id: string | number } } | [event: string | number | { id: string | number } ] | string | number | { id: string | number }, options?: RouteQueryOptions): RouteFormDefinition<'get'> => ({
    action: event.url(args, {
        [options?.mergeQuery ? 'mergeQuery' : 'query']: {
            _method: 'HEAD',
            ...(options?.query ?? options?.mergeQuery ?? {}),
        }
    }),
    method: 'get',
})

event.form = eventForm

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::replay
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:54
* @route '/webhook-shield/events/{id}/replay'
*/
export const replay = (args: { id: string | number } | [id: string | number ] | string | number, options?: RouteQueryOptions): RouteDefinition<'post'> => ({
    url: replay.url(args, options),
    method: 'post',
})

replay.definition = {
    methods: ["post"],
    url: '/webhook-shield/events/{id}/replay',
} satisfies RouteDefinition<["post"]>

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::replay
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:54
* @route '/webhook-shield/events/{id}/replay'
*/
replay.url = (args: { id: string | number } | [id: string | number ] | string | number, options?: RouteQueryOptions) => {
    if (typeof args === 'string' || typeof args === 'number') {
        args = { id: args }
    }

    if (Array.isArray(args)) {
        args = {
            id: args[0],
        }
    }

    args = applyUrlDefaults(args)

    const parsedArgs = {
        id: args.id,
    }

    return replay.definition.url
            .replace('{id}', parsedArgs.id.toString())
            .replace(/\/+$/, '') + queryParams(options)
}

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::replay
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:54
* @route '/webhook-shield/events/{id}/replay'
*/
replay.post = (args: { id: string | number } | [id: string | number ] | string | number, options?: RouteQueryOptions): RouteDefinition<'post'> => ({
    url: replay.url(args, options),
    method: 'post',
})

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::replay
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:54
* @route '/webhook-shield/events/{id}/replay'
*/
const replayForm = (args: { id: string | number } | [id: string | number ] | string | number, options?: RouteQueryOptions): RouteFormDefinition<'post'> => ({
    action: replay.url(args, options),
    method: 'post',
})

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::replay
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:54
* @route '/webhook-shield/events/{id}/replay'
*/
replayForm.post = (args: { id: string | number } | [id: string | number ] | string | number, options?: RouteQueryOptions): RouteFormDefinition<'post'> => ({
    action: replay.url(args, options),
    method: 'post',
})

replay.form = replayForm

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::replayMany
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:71
* @route '/webhook-shield/events/replay-bulk'
*/
export const replayMany = (options?: RouteQueryOptions): RouteDefinition<'post'> => ({
    url: replayMany.url(options),
    method: 'post',
})

replayMany.definition = {
    methods: ["post"],
    url: '/webhook-shield/events/replay-bulk',
} satisfies RouteDefinition<["post"]>

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::replayMany
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:71
* @route '/webhook-shield/events/replay-bulk'
*/
replayMany.url = (options?: RouteQueryOptions) => {
    return replayMany.definition.url + queryParams(options)
}

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::replayMany
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:71
* @route '/webhook-shield/events/replay-bulk'
*/
replayMany.post = (options?: RouteQueryOptions): RouteDefinition<'post'> => ({
    url: replayMany.url(options),
    method: 'post',
})

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::replayMany
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:71
* @route '/webhook-shield/events/replay-bulk'
*/
const replayManyForm = (options?: RouteQueryOptions): RouteFormDefinition<'post'> => ({
    action: replayMany.url(options),
    method: 'post',
})

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::replayMany
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:71
* @route '/webhook-shield/events/replay-bulk'
*/
replayManyForm.post = (options?: RouteQueryOptions): RouteFormDefinition<'post'> => ({
    action: replayMany.url(options),
    method: 'post',
})

replayMany.form = replayManyForm

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::purge
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:83
* @route '/webhook-shield/events'
*/
export const purge = (options?: RouteQueryOptions): RouteDefinition<'delete'> => ({
    url: purge.url(options),
    method: 'delete',
})

purge.definition = {
    methods: ["delete"],
    url: '/webhook-shield/events',
} satisfies RouteDefinition<["delete"]>

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::purge
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:83
* @route '/webhook-shield/events'
*/
purge.url = (options?: RouteQueryOptions) => {
    return purge.definition.url + queryParams(options)
}

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::purge
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:83
* @route '/webhook-shield/events'
*/
purge.delete = (options?: RouteQueryOptions): RouteDefinition<'delete'> => ({
    url: purge.url(options),
    method: 'delete',
})

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::purge
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:83
* @route '/webhook-shield/events'
*/
const purgeForm = (options?: RouteQueryOptions): RouteFormDefinition<'post'> => ({
    action: purge.url({
        [options?.mergeQuery ? 'mergeQuery' : 'query']: {
            _method: 'DELETE',
            ...(options?.query ?? options?.mergeQuery ?? {}),
        }
    }),
    method: 'post',
})

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::purge
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:83
* @route '/webhook-shield/events'
*/
purgeForm.delete = (options?: RouteQueryOptions): RouteFormDefinition<'post'> => ({
    action: purge.url({
        [options?.mergeQuery ? 'mergeQuery' : 'query']: {
            _method: 'DELETE',
            ...(options?.query ?? options?.mergeQuery ?? {}),
        }
    }),
    method: 'post',
})

purge.form = purgeForm

const WebhookDashboardController = { overview, events, event, replay, replayMany, purge }

export default WebhookDashboardController