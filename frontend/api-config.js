/**
 * ImageFlow — Runtime API Configuration
 *
 * This file is served as a plain static asset BEFORE the React bundle loads.
 * The deploy script rewrites IMAGEFLOW_API_URL with the real Function App URL
 * so no rebuild is needed when the URL changes.
 *
 * To override locally:
 *   window.IMAGEFLOW_API_BASE = "http://localhost:7071/api";
 *
 * The React app reads this in App.tsx:
 *   API_BASE = window.IMAGEFLOW_API_BASE || import.meta.env.VITE_API_BASE || "/api"
 *
 * DEPLOY SCRIPT replaces the placeholder below with sed:
 *   sed -i 's|__FUNCTION_APP_URL__|https://fun-image-trigger.azurewebsites.net/api|g' frontend/api-config.js
 */
window.IMAGEFLOW_API_BASE = "__FUNCTION_APP_URL__";
