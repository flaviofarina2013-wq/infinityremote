// Effetti dell'interfaccia. La pagina funziona anche senza questo file:
// tutto ciò che nasconde o anima è attivo solo con la classe "js" su <html>.
(() => {
  document.documentElement.classList.add('js');
  const ridotto = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  const $ = (sel, radice = document) => radice.querySelector(sel);
  const $$ = (sel, radice = document) => [...radice.querySelectorAll(sel)];

  // --- Titolo: ogni parola esce dal basso, una dopo l'altra ---
  const titolo = $('.hero h1');
  if (titolo && !ridotto) {
    const parole = titolo.textContent.trim().split(/\s+/);
    titolo.textContent = '';
    parole.forEach((parola, i) => {
      const blocco = document.createElement('span');
      blocco.className = 'parola';
      const dentro = document.createElement('span');
      dentro.className = 'parola-in';
      dentro.style.setProperty('--i', i);
      dentro.textContent = parola;
      blocco.appendChild(dentro);
      titolo.appendChild(blocco);
      if (i < parole.length - 1) titolo.appendChild(document.createTextNode(' '));
    });
  }

  // --- Barra di avanzamento e voce attiva del menu ---
  const barra = $('.barra');
  const sezioni = $$('main > section[id]');
  const voci = new Map($$('.menu a[href^="#"]').map((a) => [a.getAttribute('href').slice(1), a]));
  let daFare = false;

  function aggiorna() {
    daFare = false;
    const max = document.documentElement.scrollHeight - window.innerHeight;
    barra.style.setProperty('--avanzamento', (max > 0 ? Math.min(window.scrollY / max, 1) : 0).toFixed(4));
    const linea = window.scrollY + window.innerHeight * 0.35;
    let attiva = '';
    for (const s of sezioni) if (s.offsetTop <= linea) attiva = s.id;
    for (const [id, a] of voci) a.classList.toggle('attivo', id === attiva);
  }

  window.addEventListener('scroll', () => {
    if (!daFare) {
      daFare = true;
      requestAnimationFrame(aggiorna);
    }
  }, { passive: true });
  aggiorna();

  // --- Comparsa allo scorrimento ---
  const gruppi = $$('[data-comparsa]');
  const mostraTutto = () => {
    for (const g of gruppi) g.classList.add('visibile');
    for (const s of sezioni) s.classList.add('in-vista');
  };

  if (ridotto || !('IntersectionObserver' in window)) {
    mostraTutto();
  } else {
    const osserva = new IntersectionObserver((entrate) => {
      for (const v of entrate) {
        if (!v.isIntersecting) continue;
        v.target.classList.add('visibile');
        osserva.unobserve(v.target);
      }
    }, { rootMargin: '0px 0px -10% 0px', threshold: 0.05 });

    for (const g of gruppi) {
      [...g.children].forEach((el, i) => el.style.setProperty('--i', Math.min(i, 8)));
      osserva.observe(g);
    }

    const righe = new IntersectionObserver((entrate) => {
      for (const v of entrate) {
        if (!v.isIntersecting) continue;
        v.target.classList.add('in-vista');
        righe.unobserve(v.target);
      }
    }, { rootMargin: '0px 0px -10% 0px', threshold: 0 });
    for (const s of sezioni) righe.observe(s);
  }

  // --- Il log scorre riga per riga, come una sessione che parte ---
  const log = $('.log-body');
  if (log && !ridotto) {
    const righeLog = $$('.riga', log);
    const attesa = [0, 170, 340, 640, 1150, 1750, 2700, 2950];
    const cursore = document.createElement('span');
    cursore.className = 'cursore';
    cursore.setAttribute('aria-hidden', 'true');

    const mostra = (i) => {
      if (i >= righeLog.length) {
        cursore.remove();
        return;
      }
      const r = righeLog[i];
      r.classList.add('in');
      if (r.querySelector('.ok')) r.classList.add('lampo');
      r.appendChild(cursore);
      if (i + 1 < righeLog.length) window.setTimeout(() => mostra(i + 1), attesa[i + 1] - attesa[i]);
      else window.setTimeout(() => cursore.remove(), 1400);
    };

    const parti = () => {
      log.classList.add('fermo');
      // Due fotogrammi: il primo applica lo stato nascosto, il secondo avvia la sequenza.
      requestAnimationFrame(() => requestAnimationFrame(() => mostra(0)));
    };

    if ('IntersectionObserver' in window) {
      const avvio = new IntersectionObserver((entrate) => {
        if (!entrate[0].isIntersecting) return;
        avvio.disconnect();
        parti();
      }, { threshold: 0.3 });
      avvio.observe(log);
    } else {
      parti();
    }
  }

  // --- Pannelli a scomparsa con apertura animata ---
  if (!ridotto) {
    for (const d of $$('details')) {
      const contenuto = $('.testo', d);
      const pannello = $('summary', d);
      if (!contenuto || !pannello) continue;

      pannello.addEventListener('click', (evento) => {
        evento.preventDefault();
        if (d.dataset.animazione) return;
        d.dataset.animazione = '1';

        const finito = (azione) => {
          let fatto = false;
          const una = () => {
            if (fatto) return;
            fatto = true;
            azione();
            delete d.dataset.animazione;
          };
          contenuto.addEventListener('transitionend', una, { once: true });
          window.setTimeout(una, 420);
        };

        if (d.open) {
          contenuto.style.height = contenuto.scrollHeight + 'px';
          void contenuto.offsetHeight;
          contenuto.style.height = '0px';
          finito(() => {
            d.open = false;
            contenuto.style.height = '';
          });
        } else {
          d.open = true;
          contenuto.style.height = '0px';
          void contenuto.offsetHeight;
          contenuto.style.height = contenuto.scrollHeight + 'px';
          finito(() => {
            contenuto.style.height = '';
          });
        }
      });
    }
  }
})();
