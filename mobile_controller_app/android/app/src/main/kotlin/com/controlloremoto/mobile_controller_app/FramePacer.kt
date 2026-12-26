package com.controlloremoto.mobile_controller_app

/**
 * Decide quando mostrare ogni frame perché il movimento sia regolare.
 *
 * La rete consegna i frame a intervalli irregolari: mostrandoli appena arrivano
 * due finiscono nello stesso refresh dello schermo e il successivo resta senza,
 * cioè uno scatto. Qui ogni frame viene mostrato all'istante in cui è stato
 * catturato più un ritardo costante, appena sufficiente ad assorbire le
 * oscillazioni misurate: vicino a zero su una rete regolare, mai oltre
 * [MAX_DELAY_US]. Un frame già in ritardo esce subito, quindi il ritardo non si
 * accumula mai. Stessa logica (e prove) di frame_pacer.h sul PC.
 */
class FramePacer {
    companion object {
        const val MAX_DELAY_US = 12_000L
        private const val RESET_US = 1_000_000L
        private const val BUCKET_US = 1_000_000L
    }

    private var started = false
    private var previousMin = 0L
    private var currentMin = 0L
    private var bucketStartUs = 0L
    private var lastUs = 0L
    private var delayUs = 0.0

    private val base: Long get() = minOf(previousMin, currentMin)

    fun reset() {
        started = false
    }

    /**
     * [ptsUs]: orologio di chi cattura (basta che avanzi regolare); [nowUs]:
     * orologio locale. Ritorna l'istante locale in cui mostrare il frame.
     */
    fun onFrame(ptsUs: Long, nowUs: Long): Long {
        val delta = nowUs - ptsUs
        if (!started || delta < base - RESET_US || delta > base + RESET_US ||
            nowUs - lastUs > RESET_US
        ) {
            // Primo frame, orologio cambiato o schermo rimasto fermo a lungo.
            started = true
            previousMin = delta
            currentMin = delta
            bucketStartUs = nowUs
            delayUs = 0.0
            lastUs = nowUs
            return nowUs
        }
        lastUs = nowUs
        // Il minimo su una finestra di 1-2 s segue sia la deriva degli orologi
        // sia un cambio di percorso (P2P <-> relay).
        if (nowUs - bucketStartUs > BUCKET_US) {
            previousMin = currentMin
            currentMin = delta
            bucketStartUs = nowUs
        } else {
            currentMin = minOf(currentMin, delta)
        }
        // Sale in fretta (qualche frame) e scende piano; un singolo picco
        // enorme conta al massimo quanto il tetto.
        val target = minOf(delta - base, MAX_DELAY_US).toDouble()
        delayUs += (target - delayUs) * (if (target > delayUs) 0.25 else 0.01)
        return maxOf(nowUs, ptsUs + base + delayUs.toLong())
    }
}
