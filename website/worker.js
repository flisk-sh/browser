// Sends http://browser.flisk.si/ to https. Only "/" runs this (run_worker_first in wrangler.toml).
export default {
  fetch(request, env) {
    const url = new URL(request.url);
    if (url.protocol !== "http:") return env.ASSETS.fetch(request);
    url.protocol = "https:";
    return Response.redirect(url.href, 301);
  },
};
