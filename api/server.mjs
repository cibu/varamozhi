#!/usr/bin/env node
/**
 * Zero-dependency standalone Node.js REST API server for Mozhi 2.
 *
 * Usage:
 *   node api/server.mjs [port=8797] [host=0.0.0.0]
 *
 * Returns ONLY raw UTF-8 Mozhi 2 transliterated output (`text/plain; charset=utf-8`).
 *
 * Examples:
 *   curl "http://localhost:8797/api?q=namaskaaram"
 *   curl -X POST --data-raw "malayaaLam" http://localhost:8797/api
 */
import http from 'node:http';
import { transliterate } from './mozhi_v2_bundle.mjs';

const PORT = Number(process.argv[2] || process.env.PORT || 8797);
const HOST = process.argv[3] || process.env.HOST || '0.0.0.0';
const MAX_BODY_BYTES = 1024 * 1024; // 1 MB

const CORS_HEADERS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'GET, POST, HEAD, OPTIONS',
  'Access-Control-Allow-Headers': 'Content-Type',
};

function pickParam(params) {
  for (const key of ['q', 'text', 't', 'input']) {
    if (params.has(key)) return params.get(key) || '';
  }
  return null;
}

function sendPlain(res, status, text, headOnly = false) {
  const buf = Buffer.from(String(text), 'utf8');
  res.writeHead(status, {
    ...CORS_HEADERS,
    'Content-Type': 'text/plain; charset=utf-8',
    'Content-Length': String(buf.length),
    'Cache-Control': 'no-store',
  });
  res.end(headOnly ? undefined : buf);
}

function readBody(req) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let total = 0;
    req.on('data', (chunk) => {
      total += chunk.length;
      if (total > MAX_BODY_BYTES) {
        reject(Object.assign(new Error('Payload Too Large'), { statusCode: 413 }));
        req.destroy();
        return;
      }
      chunks.push(chunk);
    });
    req.on('end', () => resolve(Buffer.concat(chunks).toString('utf8')));
    req.on('error', reject);
  });
}

const server = http.createServer(async (req, res) => {
  const method = (req.method || 'GET').toUpperCase();
  if (method === 'OPTIONS') {
    res.writeHead(204, CORS_HEADERS);
    res.end();
    return;
  }
  if (method !== 'GET' && method !== 'HEAD' && method !== 'POST') {
    sendPlain(res, 405, 'Method Not Allowed');
    return;
  }

  let input = '';
  if (method === 'GET' || method === 'HEAD') {
    const url = new URL(req.url || '/', 'http://localhost');
    input = pickParam(url.searchParams) || '';
  } else {
    let raw = '';
    try {
      raw = await readBody(req);
    } catch (err) {
      sendPlain(res, err.statusCode || 400, err.message || 'Bad Request');
      return;
    }
    const ct = String(req.headers['content-type'] || '').toLowerCase();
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
        sendPlain(res, 400, 'Invalid JSON body');
        return;
      }
    } else if (ct.includes('application/x-www-form-urlencoded')) {
      const formVal = pickParam(new URLSearchParams(raw));
      input = formVal !== null ? formVal : raw;
    } else {
      input = raw;
    }
  }

  const output = input ? transliterate(input) : '';
  sendPlain(res, 200, output, method === 'HEAD');
});

server.listen(PORT, HOST, () => {
  process.stdout.write(`Mozhi 2 REST API listening on http://${HOST}:${PORT}/api\n`);
});
