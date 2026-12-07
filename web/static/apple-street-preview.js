/* Apple Look Around photos. Uses Apple's supported renderer;
   does not extract, store, or rehost Apple imagery. */
(() => {
  const local = ['localhost', '127.0.0.1', '[::1]'].includes(location.hostname);
  const enabled = (local || ['findacrib.com', 'www.findacrib.com'].includes(location.hostname))
    && !(local && new URLSearchParams(location.search).get('photos') === 'mapillary');
  let storedToken = '';
  if (local) { try { storedToken = sessionStorage.getItem('fac.apple_maps_token') || ''; } catch (_) {} }
  const token = (window.APPLE_MAPS_TOKEN || storedToken).trim();
  const records = new Map(), queue = [];
  // Each preview is its own document running MapKit and a WebGL Look Around
  // renderer. Five loading and twelve kept alive is fine on a desktop and
  // fatal on a phone: of 13 iPhone pages that died after the crash trace
  // learned to count them (2026-09-22), 12 had previews running, most with
  // 8–12 mounted. A touch device keeps only what is on screen, at most
  // MAX_MOUNTED, loads one at a time and never warms the next row. Loading
  // is the costly part: 2026-10-21 a phone in the Google app died at
  // "la:mount 2/1", a third WebGL document starting while two were loading.
  const TOUCH = (navigator.maxTouchPoints || 0) > 0 || matchMedia('(pointer: coarse)').matches;
  // Desktop loaded five at once until 2026-11-19: both Mac Safari pages that
  // died that week (11/17, 11/18) went within 70 ms of a batch of four
  // finishing together, 6-8 previews started in their last 2-3 s.
  const MAX_LOADING = TOUCH ? 1 : 3;
  // Two on a phone since 2026-11-30: three iPhone pages died in November
  // with one to three previews live (la:mount 1/1 twice, la:ready 1), the
  // last after starting seven in 30 s while its visitor scrolled. A phone
  // screen shows about two result cards, so the third was always off screen.
  const MAX_MOUNTED = TOUCH ? 2 : 12;
  let loading = 0;
  // Circuit breaker (2026-10-13). An iPhone page died after one photo mounted
  // 19 times in 12 s: mount, torn down ~100 ms later as it flapped in and out
  // of view, mount again, each one a fresh MapKit + WebGL document. Four such
  // loops in three weeks of crash traces, phones and Macs. A photo that
  // mounts MAX_REMOUNTS times inside REMOUNT_WINDOW sits out PARK_MS, then
  // gets a fresh try.
  const MAX_REMOUNTS = 4, REMOUNT_WINDOW = 10000, PARK_MS = 15000;
  // Counted per place, not per element (2026-11-19): every list rebuild makes
  // new tiles, so a photo the list kept rebuilding was a "new" photo each time
  // and the breaker never saw it. The 11/17 Mac page rebuilt the same eleven
  // cards every ~1.3 s while its filters changed, four fresh previews a time.
  const mountsAt = new Map();
  const placeOf = record => record.el.dataset.appleLat + ',' + record.el.dataset.appleLng;
  // The same loop spread over several photos (2026-10-23): a phone scrolling
  // its results mounted five different previews in 3.3 s, each torn down the
  // moment it was ready, and died on the fifth. Per-photo counting never saw
  // it. A touch device starts at most TOUCH_BUDGET previews per window,
  // whichever photos they are; the rest wait for the window to roll.
  // Desktop gets a budget too (2026-11-19, the two Mac Safari deaths above).
  // Phones: two starts per 15 s since 2026-11-30 (was three per 10 s, which
  // let the 11/29 iPhone start seven in 30 s and die on the seventh).
  const TOUCH_BUDGET = TOUCH ? 2 : 8, TOUCH_WINDOW = TOUCH ? 15000 : 10000;
  // A list tile waits until it has been on screen this long before it starts
  // a preview (2026-11-19). The boot feeds rebuild the list ~0.3 s after the
  // first paint, and a filter being changed rebuilds it on every step: the
  // 11/18 Mac page started four previews 10 ms after boot's first build and
  // threw all four away 250 ms later. The detail sheet's one photo, which
  // someone asked for, does not wait.
  const SETTLE_MS = 500;
  let settleTimer = null;
  // A phone starts a preview only once the list has stopped moving, and not
  // straight after tearing one down half-built (2026-12-07). One iPhone's
  // page died three times in six minutes on 12/6, twice within a second of a
  // "la:mount 1/0" that came 3-4 ms after another preview was cancelled
  // mid-load: its visitor was scrolling the results, a card sat in view half
  // a second, its preview started, the card scrolled away, the half-built
  // MapKit document was destroyed and the next one began in the same task.
  // Nothing was live either time, so the count of previews was not the
  // problem; starting one on top of a teardown, mid-scroll, was. The detail
  // sheet's one photo skips the scroll wait (someone asked for it) but not
  // the pause after a teardown.
  const STILL_MS = 600, COOL_MS = 1500;
  let lastScroll = 0, lastAbort = 0, calmTimer = null;
  if (TOUCH) addEventListener('scroll', () => { lastScroll = Date.now(); }, {capture:true, passive:true});
  let touchMounts = [], budgetTimer = null;
  const observers = new Map();
  // Steps for index.html's crash trace: how many previews were live when a
  // page died. Absent (tests, other pages) it is a no-op.
  const trace = step => { try { window.facTrace?.(step); } catch (_) {} };
  const live = () => [...records.values()].filter(r => r.view).length;
  const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
  function destroy(record) {
    if (record.loading && record.view) lastAbort = Date.now();
    record.cancel?.();
    try { record.view?.destroy(); } catch (_) {}
    record.view = null;
  }
  function prune() {
    records.forEach((record, el) => {
      if (!el.isConnected) { record.observer?.unobserve(el); destroy(record); records.delete(el); }
    });
    // On a touch device the results list keeps only what is on screen. The
    // detail sheet's one photo is left to its own teardown (release() after
    // the sheet closes); pruning it here got there first.
    const mounted = [...records.values()].filter(r => r.view);
    // Torn down once it leaves the observer's margin, not the moment it is
    // off screen: a photo that loaded just below the fold and was destroyed
    // on "ready" reloaded on the next scroll, a fresh WebGL document each
    // time (2026-10-23). MAX_MOUNTED still caps how many stay.
    if (TOUCH) {
      for (const record of mounted) {
        if (record.root && !record.visible && !onScreen(record) && !record.loading && !record.view.openDialog) destroy(record);
      }
    }
    // Elsewhere, retain a few offscreen previews so small scrolls don't
    // reload them, down to MAX_MOUNTED.
    for (const record of mounted) {
      if (mounted.filter(r => r.view).length < MAX_MOUNTED) break;
      if (!record.visible && !record.loading && !record.view?.openDialog) destroy(record);
    }
  }
  async function mount(record) {
    const {el} = record, status = el.querySelector('.apple-street-status');
    if (!token) {
      status.innerHTML = local ? '<a href="/apple-preview/">Connect Apple Maps to preview photos</a>' : 'Street photo temporarily unavailable';
      record.failed = true; return;
    }
    status.hidden = false; status.textContent = 'Loading Apple street view…';
    record.loading = true;
    trace('la:mount ' + loading + '/' + live());
    try {
      if (!el.isConnected || !record.visible) return;
      // MapKit supports one Look Around instance per document. Each tile gets
      // its own document and the browser caches the shared SDK files.
      const frame = document.createElement('iframe');
      frame.title = el.querySelector('.apple-street-canvas').getAttribute('aria-label');
      frame.src = '/static/apple-street-frame.html?v=3';
      frame.style.cssText = 'width:100%;height:100%;border:0;display:block;margin:0;padding:0';
      let expanded = false;
      function collapse() {
        if (!expanded) return;
        expanded = false;
        frame.hidePopover();
        frame.removeAttribute('popover');
        frame.style.width = frame.style.height = '100%';
        frame.contentWindow?.postMessage({type:'fac-apple-close'}, location.origin);
      }
      const escape = event => { if (event.key === 'Escape') collapse(); };
      record.view = {
        get openDialog() { return expanded; },
        close() { collapse(); },
        destroy() { collapse(); window.removeEventListener('keydown', escape); frame.remove(); }
      };
      window.addEventListener('keydown', escape);
      await new Promise(resolve => {
        let settled = false;
        const finish = (message, why) => {
          if (settled) return;
          settled = true; clearTimeout(timer); record.cancel = null;
          trace((message ? 'la:fail:' + why + ' ' : 'la:ready ') + live());
          status.hidden = !message;
          if (message) { status.textContent = message; record.failed = true; }
          resolve();
        };
        const receive = event => {
          if (event.origin !== location.origin || event.source !== frame.contentWindow) return;
          if (event.data?.type !== 'fac-apple-state') return;
          const state = event.data.state;
          if (state === 'complete') finish('');
          if (state === 'error') finish('Apple street imagery is unavailable here', 'error');
          if (state === 'browser-error') finish('Street photos are unavailable in this browser', 'browser');
          if (state === 'open' && !expanded && frame.showPopover) {
            expanded = true;
            frame.popover = 'manual';
            frame.style.width = '100vw'; frame.style.height = '100dvh';
            frame.showPopover();
          }
          if (state === 'close') collapse();
        };
        window.addEventListener('message', receive);
        const remove = record.view.destroy;
        record.view.destroy = () => { window.removeEventListener('message', receive); remove(); };
        const timer = setTimeout(() => finish('Apple street view took too long to load', 'timeout'), 45000);
        record.cancel = () => finish('');
        frame.addEventListener('load', () => frame.contentWindow.postMessage({
          type:'fac-apple-init', token,
          lat:Number(el.dataset.appleLat), lng:Number(el.dataset.appleLng)
        }, location.origin), {once:true});
        el.querySelector('.apple-street-canvas').appendChild(frame);
      });
      if (record.failed) destroy(record);
    } catch (error) {
      status.textContent = error.message || 'Apple street view is unavailable';
      status.hidden = false; record.failed = true; destroy(record);
    } finally { record.loading = false; }
  }
  function onScreen(record) {
    const rect = record.el.getBoundingClientRect();
    const bounds = record.root?.getBoundingClientRect() || {top:0, bottom:innerHeight, left:0, right:innerWidth};
    return rect.width > 0 && rect.height > 0 && rect.bottom > Math.max(0, bounds.top)
      && rect.top < Math.min(innerHeight, bounds.bottom) && rect.right > Math.max(0, bounds.left)
      && rect.left < Math.min(innerWidth, bounds.right);
  }
  function drain() {
    prune();
    // Load visible photos first. Two slots may warm the next row.
    queue.sort((a,b) => Number(onScreen(b)) - Number(onScreen(a)));
    while (loading < MAX_LOADING && queue.length) {
      const record = queue[0];
      if (!record.el.isConnected || !record.visible || record.view || record.failed || record.loading) {
        queue.shift(); record.queued = false; continue;
      }
      const prefetch = !onScreen(record);
      if (prefetch && TOUCH) break;
      // The hard ceiling. A loading preview already has its view (mount sets
      // it before the first await), so live() counts those too.
      if (live() >= MAX_MOUNTED) break;
      // Sorted on-screen first, so if this one is off screen none behind it
      // are either, and a record that already stalled off screen waits for the
      // scroll rather than taking a slot again.
      if (prefetch && (record.needsVisible
          || [...records.values()].filter(r => r.loading && !onScreen(r)).length >= 2)) break;
      const now = Date.now();
      if (record.root && now - (record.shownAt || 0) < SETTLE_MS) {
        if (!settleTimer) settleTimer = setTimeout(() => { settleTimer = null; drain(); },
          SETTLE_MS - (now - record.shownAt) + 20);
        break;
      }
      if (TOUCH) {
        const cool = COOL_MS - (now - lastAbort), still = record.root ? STILL_MS - (now - lastScroll) : 0;
        if (cool > 0 || still > 0) {
          if (!calmTimer) {
            if (cool > 0) trace('la:cool ' + live());
            calmTimer = setTimeout(() => { calmTimer = null; drain(); }, Math.max(cool, still) + 20);
          }
          break;
        }
      }
      touchMounts = touchMounts.filter(t => now - t < TOUCH_WINDOW);
      if (touchMounts.length >= TOUCH_BUDGET) {
        if (!budgetTimer) {
          trace('la:budget ' + live());
          budgetTimer = setTimeout(() => { budgetTimer = null; drain(); }, TOUCH_WINDOW - (now - touchMounts[0]) + 50);
        }
        break;
      }
      queue.shift(); record.queued = false;
      const place = placeOf(record);
      record.mounts = (mountsAt.get(place) || []).filter(t => now - t < REMOUNT_WINDOW);
      mountsAt.set(place, record.mounts);
      if (record.mounts.length >= MAX_REMOUNTS) {
        record.parked = true;
        trace('la:park ' + live());
        setTimeout(() => {
          record.parked = false; mountsAt.delete(place);
          if (record.visible && record.el.isConnected) enqueue(record);
          drain();
        }, PARK_MS);
        continue;
      }
      record.mounts.push(now);
      if (mountsAt.size > 500) mountsAt.clear();
      touchMounts.push(now);
      loading++;
      // Safari does not run an iframe that is off screen: a preview started
      // below the fold never reports back, held its slot until the 45 s
      // timeout, and every card behind it waited (2026-09-15 — three photos
      // loaded and the rest sat on "Loading…"). Hand the slot back after 6 s
      // and let that card mount for real when it scrolls into view.
      const guard = prefetch ? setTimeout(() => {
        if (!record.loading || onScreen(record)) return;
        record.needsVisible = true;
        const status = record.el.querySelector('.apple-street-status');
        destroy(record);
        if (status) { status.hidden = false; status.textContent = 'Loading Apple street view…'; }
      }, 6000) : null;
      mount(record).finally(() => {
        clearTimeout(guard);
        loading--;
        if (record.visible && record.el.isConnected) enqueue(record);
        drain();
      });
    }
  }
  function enqueue(record) {
    if (record.queued || record.loading || record.view || record.failed || record.parked) return;
    record.queued = true; queue.push(record);
  }
  function observerFor(root) {
    if (!enabled || !('IntersectionObserver' in window)) return null;
    if (!observers.has(root)) {
      observers.set(root, new IntersectionObserver(entries => {
        entries.forEach(entry => {
          const record = records.get(entry.target);
          if (!record) return;
          if (entry.isIntersecting && !record.visible) record.shownAt = Date.now();
          record.visible = entry.isIntersecting;
          if (record.visible) enqueue(record);
          // A quick scroll must not leave the new row waiting on old requests.
          else if (record.loading && !record.view?.openDialog) destroy(record);
        });
        drain();
      }, {root, rootMargin:root ? '350px 0px' : '0px'}));
    }
    return observers.get(root);
  }
  function watch(root) {
    if (!enabled) return;
    prune();
    root.querySelectorAll('[data-apple-lat]').forEach(el => {
      if (records.has(el)) return;
      const scrollRoot = el.closest('#grid');
      const observer = observerFor(scrollRoot);
      const record = {el, root:scrollRoot, observer, visible:!observer, view:null, queued:false, loading:false, failed:false};
      records.set(el, record);
      // Apple's controls open its own viewer; the address/body still opens building details.
      el.addEventListener('click', e => e.stopPropagation());
      if (observer) observer.observe(el); else enqueue(record);
    });
    drain();
  }
  function html(rec) {
    if (!enabled) return '';
    const lat=Number(rec.lat), lng=Number(rec.lng);
    if (rec.lat == null || rec.lng == null || rec.lat === '' || rec.lng === ''
      || !Number.isFinite(lat) || !Number.isFinite(lng) || Math.abs(lat)>90 || Math.abs(lng)>180)
      return '<span class="apple-street-status">Street location unavailable</span>';
    return `<div class="apple-street-preview" data-apple-lat="${lat}" data-apple-lng="${lng}">
      <div class="apple-street-canvas" aria-label="Apple street preview near ${esc(rec.a || rec.address || rec.name || 'this property')}"></div>
      <span class="apple-street-status" role="status">Loading Apple street view…</span>
    </div>`;
  }
  function release(root) {
    records.forEach((record, el) => {
      if (!root.contains(el)) return;
      record.observer?.unobserve(el); destroy(record); records.delete(el);
    });
  }
  function close(root) {
    records.forEach((record, el) => {
      if (root.contains(el)) record.view?.close?.();
    });
  }
  window.AppleStreetPreview = {enabled, provider:'apple', html, watch, release, close};
})();
