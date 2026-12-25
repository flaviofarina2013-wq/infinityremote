# Sorgente del sito

- `testi.mjs`: tutti i testi, in italiano, inglese, spagnolo e francese.
- `pagina.mjs`: la struttura della pagina.
- `stile.css`: colori, caratteri e layout.
- `modello.html`: l'intestazione con i dati per i motori di ricerca.
- `js/scena.js`: la scena 3D. `js/mondo.js`: il paesaggio di cubetti dentro lo schermo. `js/suono.js`: la colonna sonora. `js/gioco.js`: il minigioco. `js/campo.js`: lo sfondo a pixel. `js/nome.js`: il nome gigante. `js/laboratori.js`: le prove interattive. `js/disegni.js`: le schermate disegnate.

- `llm.mjs`: genera `llms.txt` e i `llms-full` di solo testo per gli LLM.

Per ricostruire `index.html`, `assets/` e i file per gli LLM dopo una modifica:

```
cd sorgente
npm install
npm run build
```

I caratteri Anybody, Instrument Sans e Martian Mono sono distribuiti con licenza SIL Open Font (testi in `caratteri/`).
