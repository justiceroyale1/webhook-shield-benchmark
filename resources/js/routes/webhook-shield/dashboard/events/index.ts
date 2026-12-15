import { queryParams, type RouteQueryOptions, type RouteDefinition, type RouteFormDefinition, applyUrlDefaults } from './../../../../wayfinder'
/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::show
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:42
* @route '/webhook-shield/events/{event}'
*/
export const show = (args: { event: string | number | { id: string | number } } | [event: string | number | { id: string | number } ] | string | number | { id: string | number }, options?: RouteQueryOptions): RouteDefinition<'get'> => ({
    url: show.url(args, options),
    method: 'get',
})

show.definition = {
    methods: ["get","head"],
    url: '/webhook-shield/events/{event}',
} satisfies RouteDefinition<["get","head"]>

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::show
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:42
* @route '/webhook-shield/events/{event}'
*/
show.url = (args: { event: string | number | { id: string | number } } | [event: string | number | { id: string | number } ] | string | number | { id: string | number }, options?: RouteQueryOptions) => {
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

    return show.definition.url
            .replace('{event}', parsedArgs.event.toString())
            .replace(/\/+$/, '') + queryParams(options)
}

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::show
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:42
* @route '/webhook-shield/events/{event}'
*/
show.get = (args: { event: string | number | { id: string | number } } | [event: string | number | { id: string | number } ] | string | number | { id: string | number }, options?: RouteQueryOptions): RouteDefinition<'get'> => ({
    url: show.url(args, options),
    method: 'get',
})

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::show
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:42
* @route '/webhook-shield/events/{event}'
*/
show.head = (args: { event: string | number | { id: string | number } } | [event: string | number | { id: string | number } ] | string | number | { id: string | number }, options?: RouteQueryOptions): RouteDefinition<'head'> => ({
    url: show.url(args, options),
    method: 'head',
})

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::show
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:42
* @route '/webhook-shield/events/{event}'
*/
const showForm = (args: { event: string | number | { id: string | number } } | [event: string | number | { id: string | number } ] | string | number | { id: string | number }, options?: RouteQueryOptions): RouteFormDefinition<'get'> => ({
    action: show.url(args, options),
    method: 'get',
})

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::show
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:42
* @route '/webhook-shield/events/{event}'
*/
showForm.get = (args: { event: string | number | { id: string | number } } | [event: string | number | { id: string | number } ] | string | number | { id: string | number }, options?: RouteQueryOptions): RouteFormDefinition<'get'> => ({
    action: show.url(args, options),
    method: 'get',
})

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::show
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:42
* @route '/webhook-shield/events/{event}'
*/
showForm.head = (args: { event: string | number | { id: string | number } } | [event: string | number | { id: string | number } ] | string | number | { id: string | number }, options?: RouteQueryOptions): RouteFormDefinition<'get'> => ({
    action: show.url(args, {
        [options?.mergeQuery ? 'mergeQuery' : 'query']: {
            _method: 'HEAD',
            ...(options?.query ?? options?.mergeQuery ?? {}),
        }
    }),
    method: 'get',
})

show.form = showForm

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
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::replayBulk
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:71
* @route '/webhook-shield/events/replay-bulk'
*/
export const replayBulk = (options?: RouteQueryOptions): RouteDefinition<'post'> => ({
    url: replayBulk.url(options),
    method: 'post',
})

replayBulk.definition = {
    methods: ["post"],
    url: '/webhook-shield/events/replay-bulk',
} satisfies RouteDefinition<["post"]>

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::replayBulk
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:71
* @route '/webhook-shield/events/replay-bulk'
*/
replayBulk.url = (options?: RouteQueryOptions) => {
    return replayBulk.definition.url + queryParams(options)
}

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::replayBulk
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:71
* @route '/webhook-shield/events/replay-bulk'
*/
replayBulk.post = (options?: RouteQueryOptions): RouteDefinition<'post'> => ({
    url: replayBulk.url(options),
    method: 'post',
})

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::replayBulk
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:71
* @route '/webhook-shield/events/replay-bulk'
*/
const replayBulkForm = (options?: RouteQueryOptions): RouteFormDefinition<'post'> => ({
    action: replayBulk.url(options),
    method: 'post',
})

/**
* @see \WebhookShield\Presentation\Http\Controllers\WebhookDashboardController::replayBulk
* @see vendor/justiceroyale1/laravel-webhook-shield/src/Presentation/Http/Controllers/WebhookDashboardController.php:71
* @route '/webhook-shield/events/replay-bulk'
*/
replayBulkForm.post = (options?: RouteQueryOptions): RouteFormDefinition<'post'> => ({
    action: replayBulk.url(options),
    method: 'post',
})

replayBulk.form = replayBulkForm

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

const events = {
    show: Object.assign(show, show),
    replay: Object.assign(replay, replay),
    replayBulk: Object.assign(replayBulk, replayBulk),
    purge: Object.assign(purge, purge),
}

export default events