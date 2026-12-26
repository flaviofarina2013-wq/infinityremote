// Costruisce il sito: node sorgente/build.mjs (dalla cartella principale, dopo "npm install" in sorgente/)
import { build } from 'esbuild'; import fs from 'node:fs'; import path from 'node:path'; import { createHash } from 'node:crypto'; import { fileURLToPath } from 'node:url';
import testi from './testi.mjs'; import { scriviLLM } from './llm.mjs'; import { testata, contenuto, piede } from './pagina.mjs';
const qui = path.dirname(fileURLToPath(import.meta.url)), fuori = path.join(qui, '..'), as = path.join(fuori, 'assets');
fs.rmSync(as, { recursive: true, force: true }); fs.mkdirSync(path.join(as, 'caratteri'), { recursive: true });
for (const f of fs.readdirSync(path.join(qui, 'caratteri'))) fs.copyFileSync(path.join(qui, 'caratteri', f), path.join(as, 'caratteri', f));
fs.copyFileSync(path.join(qui, 'musica/spot-1.mp3'), path.join(as, 'spot-1.mp3'));
const r = await build({ entryPoints: { app: path.join(qui, 'js/main.js') }, bundle: true, minify: true, format: 'esm', splitting: true, outdir: as, entryNames: '[name]-[hash]', chunkNames: '[name]-[hash]', target: 'es2021', metafile: true, legalComments: 'eof', charset: 'utf8' });
const app = Object.keys(r.metafile.outputs).find(k => /app-[^/]+\.js$/.test(k)).split('/').pop();
const css = (await build({ entryPoints: [path.join(qui, 'stile.css')], minify: true, write: false, charset: 'utf8' })).outputFiles[0].text, nc = `stile-${createHash('sha256').update(css).digest('hex').slice(0, 8)}.css`; fs.writeFileSync(path.join(as, nc), css);
const t = testi.it, h = fs.readFileSync(path.join(qui, 'modello.html'), 'utf8').replace('<!--STILE-->', `<link rel="preload" href="assets/caratteri/anybody.woff2" as="font" type="font/woff2" crossorigin>\n  <link rel="stylesheet" href="assets/${nc}">`).replace('<!--APP-->', `<script type="module" src="assets/${app}"></script>`).replace('<!--TESTATA-->', () => testata(t, 'it')).replace('<!--CONTENUTO-->', () => contenuto(t)).replace('<!--PIEDE-->', () => piede(t));
fs.writeFileSync(path.join(fuori, 'index.html'), h); scriviLLM(fuori);
for (const [k, v] of Object.entries(r.metafile.outputs)) console.log(k.split('/').pop(), (v.bytes / 1024).toFixed(0) + ' KB');
