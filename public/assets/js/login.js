(function () {
  "use strict";

  const THEME_STORAGE_KEY = "bhpTheme";
  const csrfMeta = document.querySelector('meta[name="csrf-token"]');
  const csrfToken = csrfMeta ? csrfMeta.getAttribute("content") || "" : "";

  const accessGate = document.getElementById("accessGate");
  const accessCard = document.getElementById("accessCard");
  const accessSleepBadge = document.getElementById("accessSleepBadge");
  const accessLogoAppSvg = document.getElementById("accessLogoAppSvg");
  const accessLogoMoonSvg = document.getElementById("accessLogoMoonSvg");
  const sleepClockDateEl = document.getElementById("sleepClockDate");
  const sleepClockTimeEl = document.getElementById("sleepClockTime");
  const accessTitleEl = document.getElementById("accessTitle");
  const accessDescEl = document.getElementById("accessDesc");
  const accessForm = document.getElementById("accessForm");
  const accessInput = document.getElementById("accessCode");
  const accessError = document.getElementById("accessError");
  const accessSubmit = document.getElementById("accessSubmit");

  const serverUrlPill = document.getElementById("serverUrlPill");
  const serverUrlText = document.getElementById("serverUrlText");
  const themeToggleBtn = document.getElementById("themeToggleBtn");
  const noticeEl = document.getElementById("notice");

  let noticeTimer = 0;
  let lockTimer = 0;
  let sleepClockTimer = 0;
  let idleSleepTimer = 0;
  let isLockedOut = false;
  let loginInFlight = false;
  let idleMinutes = 10;
  let lastActivityAt = Date.now();

  function showNotice(message) {
    noticeEl.textContent = message;
    noticeEl.classList.add("show");
    window.clearTimeout(noticeTimer);
    noticeTimer = window.setTimeout(function () { noticeEl.classList.remove("show"); }, 2800);
  }

  function applyTheme(theme) {
    const isDark = theme === "dark";
    document.documentElement.dataset.theme = isDark ? "dark" : "light";
    const metaTheme = document.querySelector('meta[name="theme-color"]');
    if (metaTheme) metaTheme.setAttribute("content", isDark ? "#0a1220" : "#eef4fd");
    themeToggleBtn.textContent = isDark ? "☀ Terang" : "🌙 Gelap";
    themeToggleBtn.setAttribute("aria-pressed", String(isDark));
  }
  applyTheme(document.documentElement.dataset.theme === "dark" ? "dark" : "light");
  themeToggleBtn.addEventListener("click", function () {
    const next = document.documentElement.dataset.theme === "dark" ? "light" : "dark";
    applyTheme(next);
    try { localStorage.setItem(THEME_STORAGE_KEY, next); } catch (e) {}
  });

  function updateSleepClock() {
    if (!sleepClockTimeEl || !sleepClockDateEl) return;
    const now = new Date();
    sleepClockTimeEl.textContent = now.toLocaleTimeString("id-ID", { hour: "2-digit", minute: "2-digit" }).replace(".", ":");
    sleepClockDateEl.textContent = now.toLocaleDateString("id-ID", { weekday: "long", day: "numeric", month: "long", year: "numeric" });
  }

  function stopSleepClock() {
    if (sleepClockTimer) {
      window.clearInterval(sleepClockTimer);
      sleepClockTimer = 0;
    }
  }

  function applySleepVisual(sleeping, reasonText) {
    const isSleep = Boolean(sleeping);
    document.body.classList.toggle("is-sleeping", isSleep);
    if (accessSleepBadge) accessSleepBadge.hidden = !isSleep;
    if (accessLogoAppSvg) accessLogoAppSvg.hidden = isSleep;
    if (accessLogoMoonSvg) accessLogoMoonSvg.hidden = !isSleep;
    if (isSleep) {
      updateSleepClock();
      if (!sleepClockTimer) sleepClockTimer = window.setInterval(updateSleepClock, 15000);
    } else {
      stopSleepClock();
    }
    if (accessTitleEl) {
      accessTitleEl.textContent = isSleep ? "PC Server Sedang Sleep" : "Pengendalian Barang Habis Pakai";
    }
    if (accessDescEl) {
      accessDescEl.textContent = isSleep
        ? (reasonText || "Mode Sleep aktif. Masukkan kembali kode akses untuk membangunkan sesi.")
        : "Masukkan kode akses untuk membuka aplikasi.";
    }
    if (!isLockedOut && accessSubmit) {
      accessSubmit.textContent = isSleep ? "Bangunkan & Masuk" : "Masuk";
    }
  }

  // Check initial sleep query parameter (?sleep=1 or ?sleep=manual)
  try {
    const params = new URLSearchParams(window.location.search);
    const sleepParam = params.get("sleep");
    if (sleepParam === "1") {
      applySleepVisual(true, "Aplikasi pada PC server memasuki mode sleep setelah 10 menit terbuka tanpa aktivitas. Masukkan kembali kode akses.");
    } else if (sleepParam === "manual") {
      applySleepVisual(true, "Mode sleep diaktifkan pada PC server. Masukkan kembali kode akses untuk melanjutkan.");
    } else {
      applySleepVisual(false);
    }
  } catch (e) {
    applySleepVisual(false);
  }

  function scheduleGateIdleSleep() {
    window.clearTimeout(idleSleepTimer);
    if (document.body.classList.contains("is-sleeping")) return;
    const ms = Math.max(1, idleMinutes) * 60 * 1000;
    const elapsed = Date.now() - lastActivityAt;
    if (elapsed >= ms) {
      applySleepVisual(true, "Layar kode akses memasuki mode sleep setelah 10 menit tanpa aktivitas. Masukkan kode akses untuk masuk.");
      return;
    }
    idleSleepTimer = window.setTimeout(scheduleGateIdleSleep, Math.max(500, Math.min(ms - elapsed, 30000)));
  }

  ["pointerdown", "keydown", "wheel", "touchstart", "input"].forEach(function (evtName) {
    window.addEventListener(evtName, function () {
      if (document.body.classList.contains("is-sleeping")) return;
      lastActivityAt = Date.now();
    }, { passive: true, capture: true });
  });

  async function loadServerInfo() {
    try {
      const res = await fetch("/api/server-info", { cache: "no-store" });
      if (!res.ok) return;
      const info = await res.json();
      if (info && info.localUrl) {
        const shortHost = info.serverIp && info.port ? (info.serverIp + ":" + info.port) : info.localUrl;
        serverUrlPill.dataset.copyUrl = String(info.localUrl).replace(/\/+$/, "") + "/";
        serverUrlText.textContent = "Lokal Terproteksi · " + shortHost;
        idleMinutes = Math.max(1, Number(info.sleepTimeoutMinutes) || 10);
        scheduleGateIdleSleep();
      }
    } catch (e) {
      scheduleGateIdleSleep();
    }
  }
  loadServerInfo();

  serverUrlPill.addEventListener("click", async function () {
    const copyUrl = serverUrlPill.dataset.copyUrl || (window.location.origin + "/");
    try {
      if (navigator.clipboard && navigator.clipboard.writeText) {
        await navigator.clipboard.writeText(copyUrl);
        showNotice("Alamat server lokal disalin: " + copyUrl);
        return;
      }
    } catch (e) {}
    const helper = document.createElement("textarea");
    helper.value = copyUrl;
    helper.style.position = "fixed";
    helper.style.left = "-9999px";
    document.body.appendChild(helper);
    helper.select();
    try { document.execCommand("copy"); showNotice("Alamat server lokal disalin: " + copyUrl); } catch (e) {}
    helper.remove();
  });

  accessGate.addEventListener("click", function (event) {
    if (document.body.classList.contains("is-sleeping") && !event.target.closest("button, input, a")) {
      accessInput.focus();
    }
  });

  function showAccessError(message) {
    accessError.textContent = message;
    accessError.hidden = false;
  }

  function startLockCountdown(seconds) {
    let remaining = Math.max(1, Number(seconds) || 60);
    isLockedOut = true;
    accessInput.disabled = true;
    accessSubmit.disabled = true;
    window.clearInterval(lockTimer);
    function tick() {
      if (remaining <= 0) {
        window.clearInterval(lockTimer);
        lockTimer = 0;
        isLockedOut = false;
        accessInput.disabled = false;
        accessSubmit.disabled = false;
        accessSubmit.textContent = document.body.classList.contains("is-sleeping") ? "Bangunkan & Masuk" : "Masuk";
        accessError.hidden = true;
        accessInput.focus();
        return;
      }
      accessSubmit.textContent = "Coba lagi dalam " + remaining + " detik";
      showAccessError("Terlalu banyak percobaan salah.");
      remaining -= 1;
    }
    tick();
    lockTimer = window.setInterval(tick, 1000);
  }

  // ===== Inspect-Element-Proof Private Masked Input & Challenge-Response =====
  const MASK_CHAR = "\u2022";
  const secretChars = [];

  function syncMaskedInput(caretPos) {
    if (!accessInput) return;
    accessInput.value = MASK_CHAR.repeat(secretChars.length);
    const pos = Math.max(0, Math.min(secretChars.length, Number(caretPos) || 0));
    try {
      accessInput.setSelectionRange(pos, pos);
    } catch (e) {}
  }

  function wipeSecret() {
    secretChars.length = 0;
    if (accessInput) {
      if (accessInput.getAttribute("type") !== "password") {
        accessInput.setAttribute("type", "password");
      }
      if (accessInput.type !== "password") {
        accessInput.type = "password";
      }
      if (accessInput.hasAttribute("value")) {
        accessInput.removeAttribute("value");
      }
      accessInput.value = "";
    }
  }

  function spliceSecret(start, deleteCount, insertedText) {
    const clean = String(insertedText || "").replace(/[\r\n]/g, "");
    const insArr = Array.from(clean);
    const safeStart = Math.max(0, Math.min(secretChars.length, start));
    const safeDel = Math.max(0, Math.min(secretChars.length - safeStart, deleteCount));
    if (secretChars.length - safeDel + insArr.length > 128) {
      showAccessError("Kode akses maksimal 128 karakter.");
      syncMaskedInput(safeStart);
      return;
    }
    Array.prototype.splice.apply(secretChars, [safeStart, safeDel].concat(insArr));
    syncMaskedInput(safeStart + insArr.length);
  }

  if (accessInput) {
    const attrObserver = new MutationObserver(function (mutations) {
      for (let i = 0; i < mutations.length; i++) {
        if (accessInput.getAttribute("type") !== "password" || accessInput.type !== "password") {
          wipeSecret();
          showAccessError("Keamanan aktif: perubahan tipe input tidak diizinkan.");
          break;
        }
        if (accessInput.hasAttribute("value")) {
          accessInput.removeAttribute("value");
        }
      }
    });
    attrObserver.observe(accessInput, { attributes: true, attributeFilter: ["type", "value"] });

    ["copy", "cut", "dragstart", "contextmenu"].forEach(function (evName) {
      accessInput.addEventListener(evName, function (ev) {
        ev.preventDefault();
      });
    });

    accessInput.addEventListener("beforeinput", function (ev) {
      const it = ev.inputType || "";
      const selStart = typeof accessInput.selectionStart === "number" ? accessInput.selectionStart : secretChars.length;
      const selEnd = typeof accessInput.selectionEnd === "number" ? accessInput.selectionEnd : selStart;

      if (it === "insertText" || it === "insertReplacementText") {
        ev.preventDefault();
        spliceSecret(selStart, selEnd - selStart, ev.data || "");
      } else if (it === "insertFromPaste") {
        ev.preventDefault();
        const pasteText = ev.dataTransfer ? ev.dataTransfer.getData("text") : "";
        if (pasteText) spliceSecret(selStart, selEnd - selStart, pasteText);
      } else if (it === "deleteContentBackward") {
        ev.preventDefault();
        if (selEnd > selStart) {
          spliceSecret(selStart, selEnd - selStart, "");
        } else if (selStart > 0) {
          spliceSecret(selStart - 1, 1, "");
        }
      } else if (it === "deleteContentForward") {
        ev.preventDefault();
        if (selEnd > selStart) {
          spliceSecret(selStart, selEnd - selStart, "");
        } else if (selStart < secretChars.length) {
          spliceSecret(selStart, 1, "");
        }
      } else if (it === "deleteWordBackward" || it === "deleteSoftLineBackward" || it === "deleteHardLineBackward") {
        ev.preventDefault();
        if (selEnd > selStart) {
          spliceSecret(selStart, selEnd - selStart, "");
        } else if (selStart > 0) {
          spliceSecret(0, selStart, "");
        }
      } else if (it === "deleteByCut" || it === "deleteByDrag") {
        ev.preventDefault();
      }
    });

    accessInput.addEventListener("paste", function (ev) {
      ev.preventDefault();
      const selStart = typeof accessInput.selectionStart === "number" ? accessInput.selectionStart : secretChars.length;
      const selEnd = typeof accessInput.selectionEnd === "number" ? accessInput.selectionEnd : selStart;
      const pasteText = (ev.clipboardData && ev.clipboardData.getData("text")) || "";
      if (pasteText) spliceSecret(selStart, selEnd - selStart, pasteText);
    });

    accessInput.addEventListener("input", function () {
      const domVal = accessInput.value || "";
      const expectedMask = MASK_CHAR.repeat(secretChars.length);
      if (domVal === expectedMask) return;

      if (domVal.length === 0) {
        secretChars.length = 0;
        syncMaskedInput(0);
        return;
      }

      // Extract non-mask characters (e.g., IME or fallback entry) and scrub DOM immediately
      let prefixBullets = 0;
      while (prefixBullets < domVal.length && domVal.charAt(prefixBullets) === MASK_CHAR) {
        prefixBullets += 1;
      }
      let suffixBullets = 0;
      while (suffixBullets < (domVal.length - prefixBullets) && domVal.charAt(domVal.length - 1 - suffixBullets) === MASK_CHAR) {
        suffixBullets += 1;
      }

      const middle = domVal.slice(prefixBullets, domVal.length - suffixBullets);
      if (middle.length > 0) {
        const startIdx = Math.min(prefixBullets, secretChars.length);
        const delLen = Math.max(0, secretChars.length - startIdx - Math.min(suffixBullets, secretChars.length - startIdx));
        spliceSecret(startIdx, delLen, middle);
      } else {
        // Only bullets remain, length decreased
        const newLen = Math.min(domVal.length, secretChars.length);
        secretChars.length = newLen;
        syncMaskedInput(newLen);
      }
    });
  }

  window.addEventListener("pageshow", wipeSecret);
  window.addEventListener("beforeunload", wipeSecret);
  document.addEventListener("visibilitychange", function () {
    if (document.hidden) wipeSecret();
  });

  function base64ToBytes(b64) {
    const bin = window.atob(String(b64 || ""));
    const bytes = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) {
      bytes[i] = bin.charCodeAt(i);
    }
    return bytes;
  }

  function bytesToHex(buffer) {
    const arr = new Uint8Array(buffer);
    let hex = "";
    for (let i = 0; i < arr.length; i++) {
      hex += arr[i].toString(16).padStart(2, "0");
    }
    return hex;
  }

  async function computeChallengeProof(rawCode, challengeObj, activeCsrf) {
    const enc = new TextEncoder();
    const subtle = window.crypto.subtle;
    let keyBits;
    if (challengeObj.mode === "pbkdf2") {
      const baseKey = await subtle.importKey("raw", enc.encode(rawCode), { name: "PBKDF2" }, false, ["deriveBits"]);
      const saltBytes = base64ToBytes(challengeObj.salt);
      keyBits = await subtle.deriveBits(
        { name: "PBKDF2", hash: "SHA-256", salt: saltBytes, iterations: Number(challengeObj.iterations) || 100000 },
        baseKey,
        256
      );
    } else {
      keyBits = await subtle.digest("SHA-256", enc.encode(rawCode));
    }
    const hmacKey = await subtle.importKey("raw", keyBits, { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
    const msg = String(challengeObj.challenge || "") + ":" + String(activeCsrf || "");
    const sig = await subtle.sign("HMAC", hmacKey, enc.encode(msg));
    return bytesToHex(sig);
  }

  accessForm.addEventListener("submit", async function (event) {
    event.preventDefault();
    if (accessInput.disabled || isLockedOut || loginInFlight) return;

    let rawCode = secretChars.join("").trim();
    if (!rawCode && accessInput.value && accessInput.value.indexOf(MASK_CHAR) === -1) {
      rawCode = accessInput.value.trim();
    }
    wipeSecret();

    if (!rawCode) {
      showAccessError("Kode akses wajib diisi.");
      accessInput.focus();
      return;
    }

    if (!window.crypto || !window.crypto.subtle) {
      rawCode = "";
      showAccessError("Browser tidak mendukung Web Crypto API untuk verifikasi aman.");
      return;
    }

    loginInFlight = true;
    accessSubmit.disabled = true;
    accessSubmit.textContent = "Memverifikasi...";
    try {
      const chRes = await fetch("/api/auth/challenge", {
        method: "POST",
        credentials: "same-origin",
        cache: "no-store",
        headers: {
          "Content-Type": "application/json; charset=utf-8",
          "X-Requested-With": "XMLHttpRequest",
          "X-CSRF-TOKEN": csrfToken
        },
        body: "{}"
      });
      let chData = {};
      try { chData = await chRes.json(); } catch (e) {}

      if (!chRes.ok || !chData.challengeId || !chData.challenge) {
        rawCode = "";
        if (chRes.status === 429 && chData.retryAfter) {
          startLockCountdown(chData.retryAfter);
        } else {
          showAccessError(chData.error || "Gagal memulai verifikasi aman.");
          accessInput.focus();
        }
        return;
      }

      const proof = await computeChallengeProof(rawCode, chData, csrfToken);
      rawCode = "";

      const res = await fetch("/api/auth/login", {
        method: "POST",
        credentials: "same-origin",
        cache: "no-store",
        headers: {
          "Content-Type": "application/json; charset=utf-8",
          "X-Requested-With": "XMLHttpRequest",
          "X-CSRF-TOKEN": csrfToken
        },
        body: JSON.stringify({ challengeId: chData.challengeId, proof: proof })
      });
      let data = {};
      try { data = await res.json(); } catch (e) {}

      if (res.ok && data.ok) {
        window.location.replace(data.redirect || "/pengendalian");
        return;
      }

      wipeSecret();
      accessCard.classList.remove("shake");
      void accessCard.offsetWidth;
      accessCard.classList.add("shake");

      if (res.status === 429 && data.retryAfter) {
        startLockCountdown(data.retryAfter);
      } else {
        showAccessError(data.error || "Kode akses salah. Silakan coba lagi.");
        accessInput.focus();
      }
    } catch (err) {
      rawCode = "";
      wipeSecret();
      showAccessError("Tidak dapat terhubung ke server lokal.");
    } finally {
      rawCode = "";
      loginInFlight = false;
      if (!isLockedOut) {
        accessSubmit.disabled = false;
        accessSubmit.textContent = document.body.classList.contains("is-sleeping") ? "Bangunkan & Masuk" : "Masuk";
      }
    }
  });
}());
