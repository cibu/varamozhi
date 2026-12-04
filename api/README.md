# Mozhi 2 REST API

Minimal, zero-dependency REST endpoint returning raw UTF-8 Mozhi 2 transliteration output (`text/plain; charset=utf-8`) with no JSON wrapper.

## Endpoints

| Method | Request | Response (`text/plain; charset=utf-8`) |
| --- | --- | --- |
| `GET` | `/api?q=namaskaaram` (aliases: `text`, `t`, `input`) | `നമസ്കാരം` |
| `POST` | Raw `text/plain` body: `malayaaLam` | `മലയാളം` |
| `POST` | Form body (`application/x-www-form-urlencoded`): `q=ente+kEraLam` | `എൻ്റെ കേരളം` |
| `POST` | JSON body (`application/json`): `{"q":"k`ra"}` | `ക‌്ര` |

CORS (`Access-Control-Allow-Origin: *`) is enabled for direct browser `fetch()` calls.

## Quick Start

### Standalone Node.js server (zero npm packages)

```bash
node api/server.mjs 8797
curl "http://localhost:8797/api?q=namaskaaram"
curl -X POST --data-raw "ente malayaaLam" http://localhost:8797/api
```

### Cloudflare Workers (free public HTTPS endpoint)

```bash
npx wrangler deploy api/worker.mjs --name varamozhi-api --compatibility-date 2026-01-01
```

### Deno Deploy / Local Deno

```bash
deno serve --port 8797 api/worker.mjs
```

### JavaScript / TypeScript ES Module

```js
import { transliterate, attachMozhiInput } from 'https://cibu.github.io/varamozhi/api/mozhi_v2_bundle.mjs';

console.log(transliterate('namaskaaram')); // നമസ്കാരം

// Live Malayalam typing on any <input> or <textarea>
const ctrl = attachMozhiInput(document.querySelector('#note-input'), {
  isEnabled: () => true,
});
```
