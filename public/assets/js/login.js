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
  const accessToggle = document.getElementById("accessToggle");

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

  accessToggle.addEventListener("click", function () {
    const show = accessInput.type === "password";
    accessInput.type = show ? "text" : "password";
    accessToggle.textContent = show ? "Sembunyikan" : "Tampilkan";
    accessToggle.setAttribute("aria-pressed", String(show));
    accessInput.focus();
  });

  accessForm.addEventListener("submit", async function (event) {
    event.preventDefault();
    if (accessInput.disabled || isLockedOut || loginInFlight) return;
    const code = accessInput.value.trim();
    if (!code) {
      showAccessError("Kode akses wajib diisi.");
      accessInput.focus();
      return;
    }

    loginInFlight = true;
    accessSubmit.disabled = true;
    accessSubmit.textContent = "Memverifikasi...";
    try {
      const res = await fetch("/api/auth/login", {
        method: "POST",
        credentials: "same-origin",
        cache: "no-store",
        headers: {
          "Content-Type": "application/json; charset=utf-8",
          "X-Requested-With": "XMLHttpRequest",
          "X-CSRF-TOKEN": csrfToken
        },
        body: JSON.stringify({ code: code })
      });
      let data = {};
      try { data = await res.json(); } catch (e) {}

      if (res.ok && data.ok) {
        window.location.replace(data.redirect || "/pengendalian");
        return;
      }

      accessInput.value = "";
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
      showAccessError("Tidak dapat terhubung ke server lokal.");
    } finally {
      loginInFlight = false;
      if (!isLockedOut) {
        accessSubmit.disabled = false;
        accessSubmit.textContent = document.body.classList.contains("is-sleeping") ? "Bangunkan & Masuk" : "Masuk";
      }
    }
  });
}());
