/**
 * Worker entry point.
 *
 * Everything the deployment does goes through `handle`. There is no second path:
 * the dashboard, the teacher API and the Android client are all one origin on
 * one Worker, which is the same decision the local backend made - one origin,
 * one bearer token in `Authorization`, one thing to audit, and no CORS.
 */

import { handle } from './router.js';

export default {
  async fetch(request, env, ctx) {
    return handle(request, env, ctx);
  },
};