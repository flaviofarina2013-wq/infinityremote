# Sorgente del sito

- `testi.mjs`: tutti i testi, in italiano, inglese, spagnolo e francese.
- `pagina.mjs`: la struttura della pagina.
- `stile.css`: colori, caratteri e layout.
- `modello.html`: l'intestazione con i dati per i motori di ricerca.
- `js/scena.js`: la scena 3D. `js/mondo.js`: il paesaggio di cubetti dentro lo schermo. `js/suono.js`: il sottofondo della pagina. `js/campo.js`: lo sfondo a pixel. `js/nome.js`: il nome gigante. `js/laboratori.js`: le prove interattive. `js/disegni.js`: le schermate disegnate. `js/modelli.js`: i modelli 3D dei dispositivi. `js/pellicola.js`: i fotogrammi di "E poi" e il numero di versione che gira.
- Lo spot "Come funziona" (un minuto, disegnato dal browser) segue una canzone:
  - `js/battito.js` è la griglia: tempo, colpi di cassa e rullante, capitoli. Lo usano film, lettore e pagina.
  - `js/film.js` è la regia, inquadratura per inquadratura, scritta in battiti (`b` nella parte calma, `q` dopo l'esplosione).
  - `js/palco.js` contiene il pavimento di cubetti (mare, città, scheda madre), lo sciame di pixel e l'obiettivo; `js/plastici.js` i modellini: stanza, treno, interno del PC, facciata, torre, tunnel, lucchetto e gli altri oggetti.
  - `js/cinema.js` è il lettore, che segue l'orologio dell'audio; `js/colonna.js` scarica la canzone.
  - `musica/spot-1.mp3` è l'estratto montato sulle misure di `battito.js`: un battito di attacco, otto misure calme, dodici di esplosione, coda. Se cambi brano, dagli un nome nuovo e aggiornalo in `colonna.js` e `build.mjs`.
  - I testi sono in `testi.mjs`, alla voce `film`.

- `llm.mjs`: genera `llms.txt` e i `llms-full` di solo testo per gli LLM.

Per ricostruire `index.html`, `assets/` e i file per gli LLM dopo una modifica:

```
cd sorgente
npm install
npm run build
```

I caratteri Anybody, Instrument Sans e Martian Mono sono distribuiti con licenza SIL Open Font (testi in `caratteri/`).
