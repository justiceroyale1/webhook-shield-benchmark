# Laravel Vue Docker Starter

## Starter Template Customizations (Laravel + Vue + Inertia + Wayfinder)

This repository extends [rw4lll/laravel-docker-examples](https://github.com/rw4lll/laravel-docker-examples/) with the official **Laravel Vue Starter Kit** (Inertia.js, Vue 3, TypeScript, Tailwind CSS, and Laravel Wayfinder).

### Summary of Changes Made
1. **Vue Starter Kit Scaffolding:** Installed the Vue + Inertia + TypeScript stack (`app/`, `resources/js/`, `routes/`, `tsconfig.json`, `components.json`) while preserving the `/health` and `/info` Docker healthcheck routes in `routes/web.php`.
2. **Vite & HMR Configuration (`vite.config.ts`):** Configured Vite (`vite-plus`) to bind to `0.0.0.0` on `VITE_PORT` (`5173`) with `hmr.host` set to `localhost` for seamless hot-reloading inside Docker.
3. **Production Asset Build (`docker/common/Dockerfile`):** Updated the `assets` build stage to extend `app` (with PHP 8.5 and `vendor/` installed) and copied Node.js into it so `@laravel/vite-plugin-wayfinder` can execute `php artisan wayfinder:generate` during `npm run build`.
4. **NPM & Composer Adjustments:**
   - Set `ignore-scripts=false` in `.npmrc` so `vite-plus` (`vp`) links its binary during `npm install` / `npm ci`.
   - Added `Composer\Config::disableProcessTimeout` to the `setup` script in `composer.json` to prevent 300s timeouts on initial dependency downloads.
   - Installed `fontaine` (`devDependencies`) to support optimized Bunny Font fallbacks.

### Reusing This Template for a New Project
1. Click **Use this template** on GitHub to create a new repository, then clone it.
2. Update `name:` in `compose.dev.yaml` and `compose.prod.yaml` so Docker container and volume names are unique to the new project.
3. Copy `.env.example` to `.env`, set `UID`/`GID` (on Linux/WSL), and run:
   ```bash
   docker compose -f compose.dev.yaml up -d
   docker compose -f compose.dev.yaml exec workspace composer setup
   docker compose -f compose.dev.yaml exec workspace npm run dev
   ```
