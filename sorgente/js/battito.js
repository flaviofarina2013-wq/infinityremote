// La griglia dello spot: 89,2 battiti al minuto. Regia, musica, capitoli e pagina prendono i tempi da qui.
export const BT = 60 / 89.2;                       // un battito, in secondi
export const PRE = BT;                             // un battito di buio prima della musica
export const DROP = PRE + 32 * BT;                 // otto misure calme, poi l'esplosione
export const FINALE = DROP + 48 * BT;              // dodici misure dopo si apre il finale
export const DURATA = FINALE + 9 * BT;
export const CARTA = FINALE + 5.4 * BT;            // da qui compaiono i pulsanti per scaricare
export const calma = b => PRE + b * BT, colpo = q => DROP + q * BT;
/* la batteria dell'esplosione, ogni due misure: cassa, rullante e un battito di vuoto */
export const CASSA = [], RULLANTE = [], VUOTI = [];
for (let f = 0; f < 48; f += 8) { CASSA.push(...[0, 1.5, 2.5, 4, 4.75, 5.5, 6.5].map(x => x + f)); RULLANTE.push(...[1, 3, 5, 7].map(x => x + f)); VUOTI.push(f + 3); }
/* i battiti in cui si scrive ogni cifra dell'ID, e quello in cui si preme Connetti */
export const CIFRE = [24, 24.5, 25, 25.5, 26, 26.5, 27, 27.5, 28], PREME = 31;
export const CAPITOLI = [0, calma(8), calma(12), calma(18), calma(23), DROP, colpo(26), colpo(32), colpo(40), FINALE].map(t => Math.round(t * 100) / 100);
