// Tijori browser keys (ADR-008 Part 2).
//
// A trusted browser keeps the account's root key locked with a "storage
// lock": an AES-256-GCM key made by Web Crypto as NON-EXPORTABLE and kept in
// IndexedDB. The browser can use it but cannot hand it out, so a copy of the
// browser's files is useless anywhere else. The root key itself is never
// stored readable.
//
//   record  { lock: CryptoKey (AES-GCM, extractable: false),
//             iv: 12 random bytes, sealed: AES-GCM(root key),
//             deviceId, v: 1 }
//   AAD     "tijori-browser-root-key-v1|user:<user id>"
//
// Not secret: which account an email signed in as here (to find the device
// ID before sign-in), under "account:<email>".
(function () {
  "use strict";
  var DB = "tijori-keys";
  var STORE = "keys";

  function open() {
    return new Promise(function (resolve, reject) {
      var req = indexedDB.open(DB, 1);
      req.onupgradeneeded = function () { req.result.createObjectStore(STORE); };
      req.onsuccess = function () { resolve(req.result); };
      req.onerror = function () { reject(req.error); };
    });
  }

  function run(mode, work) {
    return open().then(function (db) {
      return new Promise(function (resolve, reject) {
        var tx = db.transaction(STORE, mode);
        var req = work(tx.objectStore(STORE));
        tx.oncomplete = function () { db.close(); resolve(req ? req.result : undefined); };
        tx.onerror = function () { db.close(); reject(tx.error); };
        tx.onabort = function () { db.close(); reject(tx.error); };
      });
    });
  }

  function get(key) { return run("readonly", function (s) { return s.get(key); }); }
  function put(key, value) { return run("readwrite", function (s) { return s.put(value, key); }); }
  function del(key) { return run("readwrite", function (s) { return s.delete(key); }); }

  function aad(userId) {
    return new TextEncoder().encode("tijori-browser-root-key-v1|user:" + userId);
  }

  window.tijoriKeys = {
    // Locks [rootKey] (Uint8Array) for [userId] with a new storage lock.
    save: function (userId, rootKey, deviceId) {
      return crypto.subtle.generateKey(
        { name: "AES-GCM", length: 256 }, false, ["encrypt", "decrypt"]
      ).then(function (lock) {
        var iv = crypto.getRandomValues(new Uint8Array(12));
        return crypto.subtle.encrypt(
          { name: "AES-GCM", iv: iv, additionalData: aad(userId) }, lock, rootKey
        ).then(function (sealed) {
          return put("root:" + userId, {
            lock: lock, iv: iv, sealed: new Uint8Array(sealed), deviceId: deviceId, v: 1,
          });
        });
      });
    },

    // The root key for [userId], or null if this browser keeps none.
    open: function (userId) {
      return get("root:" + userId).then(function (rec) {
        if (!rec) return null;
        return crypto.subtle.decrypt(
          { name: "AES-GCM", iv: rec.iv, additionalData: aad(userId) }, rec.lock, rec.sealed
        ).then(function (clear) { return new Uint8Array(clear); });
      });
    },

    deviceId: function (userId) {
      return get("root:" + userId).then(function (rec) { return rec ? rec.deviceId : null; });
    },

    forget: function (userId) { return del("root:" + userId); },

    rememberAccount: function (email, userId) {
      return put("account:" + email.toLowerCase(), userId);
    },

    account: function (email) {
      return get("account:" + email.toLowerCase()).then(function (v) { return v || null; });
    },

    // For tests: whether the stored lock could be exported (must be false).
    lockExportable: function (userId) {
      return get("root:" + userId).then(function (rec) {
        return rec ? rec.lock.extractable : null;
      });
    },
  };
})();
