/* Building chat encryption for findacrib.com (owner, 2026-10-19: chat on the
 * web too). The same scheme as the iPhone app's ChatCrypto
 * (ios/FindACrib/Services/BuildingChat.swift), byte for byte, so a message
 * sealed in Safari opens on a phone and the other way round:
 *
 *   wrap key  = HKDF-SHA256(X25519(mine, theirs), salt, "fac-chat-v1|<bbl>", 32)
 *   body      = ChaCha20-Poly1305(message key)   as nonce(12) | ciphertext | tag(16)
 *   keys[id]  = ChaCha20-Poly1305(wrap key)(message key), same layout
 *
 * X25519 and HKDF come from WebCrypto; ChaCha20-Poly1305 from the vendored
 * @noble/ciphers (static/chat/noble-chacha.js, window.facChaCha).
 *
 * This browser's key never leaves it: a non-extractable X25519 CryptoKey kept
 * in IndexedDB beside a random device id. Its public half is published in
 * chat_devices; senders wrap for "<account>:<device>" (db/0067).
 *
 * Version 2 (2026-12-28, db/0087) makes a wrap quantum-safe: a chat recorded
 * today cannot be opened later by a quantum computer that breaks X25519. A
 * member who published an ML-KEM-768 key (kem_key) is sent
 *
 *   keys[id]  = "2." + base64( ML-KEM ciphertext(1088) | ChaCha20-Poly1305(wrap key)(message key) )
 *   wrap key  = HKDF-SHA256( X25519(mine, theirs) | ML-KEM shared secret,
 *                            salt | ML-KEM ciphertext, "fac-chat-v2|<bbl>", 32 )
 *
 * so opening it needs both the X25519 key and the ML-KEM key. A member with
 * no ML-KEM key (an older app, an iPhone below iOS 26) is still sent the
 * version 1 wrap, and a version 1 wrap still opens. ML-KEM comes from the
 * vendored @noble/post-quantum (static/chat/noble-mlkem.js, window.facMlKem);
 * its 64-byte seed is kept in IndexedDB encrypted under an AES key that can
 * be used but not exported.
 */
(function (root) {
  'use strict';
  var subtle = root.crypto && root.crypto.subtle;
  var enc = new TextEncoder();

  function b64(bytes) { var s = ''; for (var i = 0; i < bytes.length; i++) s += String.fromCharCode(bytes[i]); return btoa(s); }
  function unb64(str) { var s = atob(str), out = new Uint8Array(s.length); for (var i = 0; i < s.length; i++) out[i] = s.charCodeAt(i); return out; }
  function random(n) { var a = new Uint8Array(n); root.crypto.getRandomValues(a); return a; }
  function hex(bytes) { return Array.prototype.map.call(bytes, function (b) { return ('0' + b.toString(16)).slice(-2); }).join(''); }

  function chachaSeal(key, plain) {
    var nonce = random(12), ct = root.facChaCha(key, nonce).encrypt(plain);
    var out = new Uint8Array(12 + ct.length); out.set(nonce); out.set(ct, 12); return out;
  }
  function chachaOpen(key, combined) {
    if (combined.length < 28) throw new Error('short box');
    return root.facChaCha(key, combined.subarray(0, 12)).decrypt(combined.subarray(12));
  }

  function importPublic(pubB64) {
    var raw = unb64(pubB64);
    if (raw.length !== 32) return Promise.reject(new Error('bad key'));
    return subtle.importKey('raw', raw, { name: 'X25519' }, true, []);
  }

  function wrappingKey(myPrivate, theirPublic, salt, bbl) {
    return subtle.deriveBits({ name: 'X25519', public: theirPublic }, myPrivate, 256)
      .then(function (shared) { return subtle.importKey('raw', shared, 'HKDF', false, ['deriveBits']); })
      .then(function (ikm) {
        return subtle.deriveBits({ name: 'HKDF', hash: 'SHA-256', salt: salt, info: enc.encode('fac-chat-v1|' + bbl) }, ikm, 256);
      })
      .then(function (bits) { return new Uint8Array(bits); });
  }

  var KEM_PUBLIC = 1184, KEM_CT = 1088, KEM_SEED = 64, V2 = '2.';
  function join(a, b) { var out = new Uint8Array(a.length + b.length); out.set(a); out.set(b, a.length); return out; }
  function hasKem() { return !!root.facMlKem; }
  /* This file fetches the ML-KEM library itself, so a page needs no new script
   * tag and a copy of this file served from a cache still finds it. If it does
   * not load, everything here keeps working on version 1 wraps. */
  var kemReady = hasKem() || !root.document ? Promise.resolve() : new Promise(function (resolve) {
    var el = root.document.createElement('script');
    el.src = '/static/chat/noble-mlkem.js?v=1';
    el.onload = el.onerror = function () { resolve(); };
    root.document.head.appendChild(el);
  });

  /* Version 2: both secrets in, bound to the message salt and the ML-KEM ciphertext. */
  function wrappingKeyV2(myPrivate, theirPublic, salt, bbl, kemSecret, kemCt) {
    return subtle.deriveBits({ name: 'X25519', public: theirPublic }, myPrivate, 256)
      .then(function (shared) { return subtle.importKey('raw', join(new Uint8Array(shared), kemSecret), 'HKDF', false, ['deriveBits']); })
      .then(function (ikm) {
        return subtle.deriveBits({ name: 'HKDF', hash: 'SHA-256', salt: join(salt, kemCt), info: enc.encode('fac-chat-v2|' + bbl) }, ikm, 256);
      })
      .then(function (bits) { return new Uint8Array(bits); });
  }

  /* members: { id: publicKeyBase64 } — "<uid>" for a phone, "<uid>:<device>" for a browser.
   * kemKeys: { id: ML-KEM public key base64 } for the members who published one; they get a
   * version 2 wrap. opts.kemRandom is only passed by tests. */
  function seal(plain, bbl, myPrivate, members, kemKeys, opts) {
    var messageKey = random(32), salt = random(16);
    var body = chachaSeal(messageKey, plain), keys = {};
    var ids = Object.keys(members);
    return kemReady.then(function () { return Promise.all(ids.map(function (id) {
      return importPublic(members[id])
        .then(function (pub) {
          var kemPub = kemKeys && kemKeys[id] && hasKem() ? unb64(kemKeys[id]) : null;
          if (!kemPub || kemPub.length !== KEM_PUBLIC) {
            return wrappingKey(myPrivate, pub, salt, bbl).then(function (w) { keys[id] = b64(chachaSeal(w, messageKey)); });
          }
          var kem = root.facMlKem.encapsulate(kemPub, opts && opts.kemRandom);
          return wrappingKeyV2(myPrivate, pub, salt, bbl, kem.sharedSecret, kem.cipherText)
            .then(function (w) { keys[id] = V2 + b64(join(kem.cipherText, chachaSeal(w, messageKey))); });
        })
        .catch(function () { /* one bad published key must not stop the message */ });
    })); }).then(function () { return { salt: b64(salt), ciphertext: b64(body), keys: keys }; });
  }

  /* kemSeed: this device's ML-KEM seed (Uint8Array), needed for a version 2 wrap. */
  function open(sealed, bbl, myId, myPrivate, senderPublicB64, kemSeed) {
    var wrapped = sealed.keys && sealed.keys[myId];
    if (!wrapped) return Promise.reject(new Error('not for this device'));
    if (wrapped.slice(0, 2) !== V2) {
      return importPublic(senderPublicB64)
        .then(function (pub) { return wrappingKey(myPrivate, pub, unb64(sealed.salt), bbl); })
        .then(function (w) { return chachaOpen(chachaOpen(w, unb64(wrapped)), unb64(sealed.ciphertext)); });
    }
    var raw = unb64(wrapped.slice(2));
    if (raw.length <= KEM_CT + 28) return Promise.reject(new Error('short wrap'));
    var kemCt = raw.subarray(0, KEM_CT), box = raw.subarray(KEM_CT);
    return kemReady
      .then(function () {
        if (!kemSeed || !hasKem()) throw new Error('this wrap needs a key this device does not have');
        return importPublic(senderPublicB64);
      })
      .then(function (pub) {
        var secret = root.facMlKem.decapsulate(kemCt, root.facMlKem.keygen(kemSeed).secretKey);
        return wrappingKeyV2(myPrivate, pub, unb64(sealed.salt), bbl, secret, kemCt);
      })
      .then(function (w) { return chachaOpen(chachaOpen(w, box), unb64(sealed.ciphertext)); });
  }

  /* ---- this browser's identity (IndexedDB) ---- */
  var DB = 'fac-chat', STORE = 'keys', ID = 'identity-v1';
  function idb(mode, fn) {
    return new Promise(function (resolve, reject) {
      var req = root.indexedDB.open(DB, 1);
      req.onupgradeneeded = function () { req.result.createObjectStore(STORE); };
      req.onerror = function () { reject(req.error); };
      req.onsuccess = function () {
        var tx = req.result.transaction(STORE, mode), r = fn(tx.objectStore(STORE));
        tx.oncomplete = function () { resolve(r && r.result); req.result.close(); };
        tx.onerror = function () { reject(tx.error); };
      };
    });
  }
  /* A new ML-KEM key: its seed encrypted under a fresh AES key that can be used but not exported. */
  function newKem() {
    var seed = random(KEM_SEED), pub = b64(root.facMlKem.keygen(seed).publicKey), iv = random(12);
    return subtle.generateKey({ name: 'AES-GCM', length: 256 }, false, ['encrypt', 'decrypt']).then(function (wrapKey) {
      return subtle.encrypt({ name: 'AES-GCM', iv: iv }, wrapKey, seed).then(function (sealed) {
        seed.fill(0);
        return { kemPublic: pub, kemWrapKey: wrapKey, kemIv: iv, kemSealed: new Uint8Array(sealed) };
      });
    });
  }
  /* The ML-KEM seed of an identity, to open version 2 wraps; null when it has none. */
  function kemSeed(me) {
    if (!me || !me.kemWrapKey || !me.kemSealed) return Promise.resolve(null);
    return subtle.decrypt({ name: 'AES-GCM', iv: me.kemIv }, me.kemWrapKey, me.kemSealed)
      .then(function (bits) { return new Uint8Array(bits); }, function () { return null; });
  }
  function withKem(me) {
    if (me.kemPublic || !hasKem()) return Promise.resolve(me);
    return newKem().then(function (kem) {
      var next = Object.assign({}, me, kem);
      return idb('readwrite', function (s) { return s.put(next, ID); }).then(function () { return next; });
    }).catch(function () { return me; });   /* without it this browser still gets version 1 wraps */
  }
  function identity() {
    return kemReady.then(function () { return idb('readonly', function (s) { return s.get(ID); }); }).then(function (found) {
      /* An identity made before 2026-12-28 gains its ML-KEM key here. */
      if (found && found.privateKey && found.publicKey && found.deviceId) return withKem(found);
      return subtle.generateKey({ name: 'X25519' }, false, ['deriveBits']).then(function (kp) {
        return subtle.exportKey('raw', kp.publicKey).then(function (raw) {
          var me = { deviceId: hex(random(8)), privateKey: kp.privateKey, publicKey: b64(new Uint8Array(raw)) };
          return idb('readwrite', function (s) { return s.put(me, ID); }).then(function () { return withKem(me); });
        });
      });
    });
  }

  /* Can this browser do it? X25519 in WebCrypto: Safari 17, Chrome 133, Firefox 130. */
  function supported() {
    if (!subtle || !root.indexedDB || !root.facChaCha) return Promise.resolve(false);
    return subtle.generateKey({ name: 'X25519' }, false, ['deriveBits']).then(function () { return true; }, function () { return false; });
  }

  root.FacChatCrypto = { seal: seal, open: open, identity: identity, supported: supported, kemSeed: kemSeed,
                         hasKem: hasKem, b64: b64, unb64: unb64, _wrappingKey: wrappingKey };
})(typeof window !== 'undefined' ? window : globalThis);
