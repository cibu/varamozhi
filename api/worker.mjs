/**
 * Zero-dependency Mozhi 2 REST API Fetch Handler
 * (Cloudflare Workers, Vercel Edge, Deno Deploy, Bun).
 *
 * Returns ONLY raw UTF-8 Mozhi 2 transliterated output (`text/plain; charset=utf-8`).
 *
 * Endpoints:
 *   GET  /?q=<manglish>   (or /api?q=..., aliases: text=, t=, input=)
 *   POST /                (or /api; body: raw text/plain, form q=..., or JSON {"q":"..."})
 */
import { transliterate } from './mozhi_v2_bundle.mjs';

const MAX_INPUT_BYTES = 1024 * 1024; // 1 MB guardrail

const CORS_HEADERS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'GET, POST, HEAD, OPTIONS',
  'Access-Control-Allow-Headers': 'Content-Type',
};

function textResponse(body, status = 200) {
  return new Response(body, {
    status,
    headers: {
      ...CORS_HEADERS,
      'Content-Type': 'text/plain; charset=utf-8',
      'Cache-Control': 'no-store',
    },
  });
}

function pickParam(params) {
  for (const key of ['q', 'text', 't', 'input']) {
    if (params.has(key)) return params.get(key) || '';
  }
  return null;
}

export async function handleRequest(request) {
  const method = (request.method || 'GET').toUpperCase();
  if (method === 'OPTIONS') {
    return new Response(null, { status: 204, headers: CORS_HEADERS });
  }
  if (method !== 'GET' && method !== 'HEAD' && method !== 'POST') {
    return textResponse('Method Not Allowed', 405);
  }

  let input = '';
  if (method === 'GET' || method === 'HEAD') {
    const url = new URL(request.url);
    input = pickParam(url.searchParams) || '';
  } else {
    const raw = await request.text();
    if (raw.length > MAX_INPUT_BYTES) {
      return textResponse('Payload Too Large', 413);
    }
    const ct = (request.headers.get('content-type') || '').toLowerCase();
    if (ct.includes('application/json')) {
      try {
        const parsed = JSON.parse(raw);
        if (typeof parsed === 'string') {
          input = parsed;
        } else if (parsed && typeof parsed === 'object') {
          const val = parsed.q ?? parsed.text ?? parsed.t ?? parsed.input ?? '';
          input = String(val);
        }
      } catch (_err) {
        return textResponse('Invalid JSON body', 400);
      }
    } else if (ct.includes('application/x-www-form-urlencoded')) {
      const formVal = pickParam(new URLSearchParams(raw));
      input = formVal !== null ? formVal : raw;
    } else {
      input = raw;
    }
  }

  const output = input ? transliterate(input) : '';
  if (method === 'HEAD') {
    return new Response(null, {
      status: 200,
      headers: {
        ...CORS_HEADERS,
        'Content-Type': 'text/plain; charset=utf-8',
        'Cache-Control': 'no-store',
      },
    });
  }
  return textResponse(output, 200);
}

export default { fetch: handleRequest };
