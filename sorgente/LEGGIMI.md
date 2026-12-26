# Sorgente del sito

- `testi.mjs`: tutti i testi, in italiano, inglese, spagnolo e francese.
- `pagina.mjs`: la struttura della pagina.
- `stile.css`: colori, caratteri e layout.
- `modello.html`: l'intestazione con i dati per i motori di ricerca.
- `js/scena.js`: la scena 3D. `js/mondo.js`: il paesaggio di cubetti dentro lo schermo. `js/suono.js`: la colonna sonora. `js/campo.js`: lo sfondo a pixel. `js/nome.js`: il nome gigante. `js/laboratori.js`: le prove interattive. `js/disegni.js`: le schermate disegnate. `js/modelli.js`: i modelli 3D dei dispositivi. `js/pellicola.js`: i fotogrammi di "E poi" e il numero di versione che gira.
- Lo spot "Come funziona" (56 secondi, disegnato dal browser): `js/film.js` è la regia, scena per scena; `js/palco.js` il pavimento di cubetti, lo sciame di pixel e la cinepresa; `js/colonna.js` la musica, sintetizzata sugli stessi secondi dei tagli; `js/cinema.js` il lettore. Per spostare un taglio cambia lo stesso secondo in `film.js` e in `colonna.js`. I testi sono in `testi.mjs`, alla voce `film`.

- `llm.mjs`: genera `llms.txt` e i `llms-full` di solo testo per gli LLM.

Per ricostruire `index.html`, `assets/` e i file per gli LLM dopo una modifica:

```
cd sorgente
npm install
npm run build
```

I caratteri Anybody, Instrument Sans e Martian Mono sono distribuiti con licenza SIL Open Font (testi in `caratteri/`).
