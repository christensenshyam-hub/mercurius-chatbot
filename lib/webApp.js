'use strict';

// Mercurius on the web (web/app.html): the full-page chat and Learning Path,
// on the same /api/chat as the iPhone app and the club widget. Served at /app
// only while WEB_APP_ENABLED is set, so merging this ships nothing public.

const path = require('node:path');

const WEB_APP_FILE = path.join(__dirname, '..', 'web', 'app.html');

function webAppEnabled(env = process.env) {
  return /^(1|true)$/i.test(String(env.WEB_APP_ENABLED || '').trim());
}

module.exports = { WEB_APP_FILE, webAppEnabled };
