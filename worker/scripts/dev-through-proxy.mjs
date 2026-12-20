// Runs the Worker locally like `wrangler dev`, but sends its outbound fetches
// through the HTTP(S) proxy named in HTTPS_PROXY.
//
// Why: wrangler dev runs the Worker inside workerd, whose outbound fetch ignores
// HTTPS_PROXY (wrangler's "We'll use your proxy" banner only covers wrangler's
// own Node requests). From a network where OpenRouter gates Anthropic models by
// region, /chat then fails with 403 "This model is not available in your
// region". Miniflare's outboundService hands every Worker fetch to this Node
// process, and Node's fetch honours HTTPS_PROXY / NO_PROXY when started with
// --use-env-proxy (see the "dev:proxy" npm script).
import { unstable_startWorker } from "wrangler";

const proxyURL = process.env.HTTPS_PROXY || process.env.https_proxy;
if (!proxyURL) {
  throw new Error(
    "HTTPS_PROXY is not set, so the Worker's requests would leave without a proxy. " +
      "Export HTTPS_PROXY (for example http://127.0.0.1:7890), or use `npm run dev` when no proxy is needed."
  );
}

const worker = await unstable_startWorker({
  config: "wrangler.toml",
  dev: {
    // The app-facing routes have no authentication, so stay on loopback.
    server: { hostname: "127.0.0.1", port: 8787 },
    // Miniflare passes its own Request; giving it as RequestInit keeps the
    // method, headers, streamed body and duplex mode intact.
    outboundService: (workerRequest) => fetch(workerRequest.url, workerRequest),
  },
});

console.log(`Clicky Worker ready on ${await worker.url}, outbound requests via ${proxyURL}`);

for (const signal of ["SIGINT", "SIGTERM"]) {
  process.once(signal, async () => {
    await worker.dispose();
    process.exit(0);
  });
}
