import WebhookIngestionController from './WebhookIngestionController'
import WebhookDashboardController from './WebhookDashboardController'

const Controllers = {
    WebhookIngestionController: Object.assign(WebhookIngestionController, WebhookIngestionController),
    WebhookDashboardController: Object.assign(WebhookDashboardController, WebhookDashboardController),
}

export default Controllers