(function () {
  "use strict";

  const MONTHS_ID = [
    "", "Januari", "Februari", "Maret", "April", "Mei", "Juni",
    "Juli", "Agustus", "September", "Oktober", "November", "Desember"
  ];
  const SHEET_PREFIXES = [
    "", "Jan", "Feb", "Mar", "Apr", "Mei", "Juni",
    "Juli", "Agust", "Sept", "Okt", "Nov", "Des"
  ];
  const SUGGESTED_ROOMS = [
    "MAWAR", "THT", "GIGI", "OBGYN", "BEDAH", "JANTUNG 1", "JANTUNG 2", "BEDAH SARAF", "SARAF",
    "ANAK 1", "ANAK 2", "DALAM 1", "DALAM 2", "GERIATRI", "KULIT", "FISIOTERAPI", "REHAB MEDIK",
    "ORTHOPEDI", "MELATI", "DOTS", "THALASEMIA", "HEMODIALISA", "TB RO", "IGD",
    "GINCU 1", "GINCU 2", "GINCU 3", "GINCU 4", "NICU", "MANALAGI 1", "MANALAGI 2",
    "CENGKIR 1", "CENGKIR 2", "CENGKIR 3", "ARUMANIS", "KK1", "KK2", "KK3", "GOLEK",
    "DEPO RANAP", "DEPO RAJAL", "DEPO IGD", "DEPO GUDANG", "DEPO IBS",
    "JKN", "PMKP", "PKRS", "KOMPER", "KOMDIK", "IPSRS", "RT", "IT", "GIZI", "LAUNDRY", "PPI",
    "KASIR RAJAL", "KASIR RANAP", "PENDAFTARAN RANAP", "PENDAFTARAN IGD", "PENDAFTARAN RAJAL & APM", "MEDREK KANTOR",
    "DIREKTUR", "WADIRUM YAN KEU", "UMPEG & DIKLAT", "PPH", "KEUANGAN", "PENUNJANG MEDIK", "PELAYANAN MEDIK", "BIDANG PERAWATAN",
    "IBS & RR", "LAB CENTRAL", "LAB IGD", "LAB PA", "CSSD", "CATH LAB", "RADIOLOGI SENTRAL", "RADIOLOGI IGD",
    "SECURITY", "AMBULANS", "MORTUARY"
  ];
  const SUGGESTED_ITEMS = [
    "Tinta Epson 003 Hitam", "Tinta Epson 003 Cyan", "Tinta Epson 003 Magenta", "Tinta Epson 003 Yellow",
    "Ribbon Epson LQ-310", "Kertas Thermal 80mm", "Kabel LAN Cat6", "Konektor RJ45",
    "Mouse USB", "Keyboard USB", "SSD 256 GB", "RAM 8 GB DDR4", "Kabel HDMI", "Kabel VGA",
    "Kabel Power PC", "Switch Hub 8 Port", "Baterai CMOS CR2032", "Thermal Paste"
  ];

  const THEME_STORAGE_KEY = "bhpTheme";
  const CACHE_STORAGE_KEY = "bhpItemsCache_v2";
  const PAGE_SIZE_KEY = "bhpPageSize";

  const csrfMeta = document.querySelector('meta[name="csrf-token"]');
  const csrfToken = csrfMeta ? csrfMeta.getAttribute("content") || "" : "";

  const todayEl = document.getElementById("today");
  const serverUrlPill = document.getElementById("serverUrlPill");
  const quickBackupBtn = document.getElementById("quickBackupBtn");
  const quickSyncBtn = document.getElementById("quickSyncBtn");
  const themeToggleBtn = document.getElementById("themeToggleBtn");
  const yearSelect = document.getElementById("yearSelect");
  const monthSheetTabs = document.getElementById("monthSheetTabs");
  const activeSheetBadge = document.getElementById("activeSheetBadge");
  const sheetDocSub = document.getElementById("sheetDocSub");
  const sheetDocMonth = document.getElementById("sheetDocMonth");
  const tableRows = document.getElementById("tableRows");
  const emptyState = document.getElementById("emptyState");
  const emptyTitle = document.getElementById("emptyTitle");
  const emptyDesc = document.getElementById("emptyDesc");
  const tablePagination = document.getElementById("tablePagination");
  const resultCountEl = document.getElementById("resultCount");
  const storageStatusEl = document.getElementById("storageStatus");
  const searchInput = document.getElementById("searchInput");
  const roomFilter = document.getElementById("roomFilter");
  const statusFilter = document.getElementById("statusFilter");
  const activeFiltersBar = document.getElementById("activeFiltersBar");
  const yearlyRecapRows = document.getElementById("yearlyRecapRows");
  const yearlyRecapFoot = document.getElementById("yearlyRecapFoot");
  const recapTitle = document.getElementById("recapTitle");
  const noticeEl = document.getElementById("notice");

  const formModal = document.getElementById("formModal");
  const bhpForm = document.getElementById("bhpForm");
  const detailModal = document.getElementById("detailModal");
  const deleteConfirmModal = document.getElementById("deleteConfirmModal");
  const exportModal = document.getElementById("exportModal");
  const importProgressModal = document.getElementById("importProgressModal");
  const manualBookModal = document.getElementById("manualBookModal");

  let items = [];
  let selectedYear = new Date().getFullYear();
  let selectedMonth = new Date().getMonth() + 1;
  let sortKey = "no";
  let sortDir = "asc";
  let currentPage = 1;
  let pageSize = 25;
  try {
    const savedSize = Number(localStorage.getItem(PAGE_SIZE_KEY));
    if ([10, 25, 50, 100, 0].indexOf(savedSize) !== -1) pageSize = savedSize;
  } catch (e) {}

  let exportScope = "month";
  let itemsLoadedOnce = false;
  let itemsRequestInFlight = false;
  let lastEtag = "";
  let lastCheckAt = 0;
  let prefetchedPromise = null;
  let noticeTimer = 0;
  let activeDetailItem = null;
  let pendingDeleteItem = null;
  let deleteInProgress = false;
  let importBusy = false;
  let monthTouchedManually = false;

  // ===== Helpers =====
  function safeText(value) {
    return String(value == null ? "" : value).replace(/[&<>"']/g, function (c) {
      return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c];
    });
  }
  function xmlSafe(value) {
    return String(value == null ? "" : value)
      .replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F]/g, "")
      .replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;").replace(/'/g, "&apos;");
  }
  function protectCsvFormula(value) {
    const str = String(value == null ? "" : value);
    if (!str) return "";
    const ch = str.charAt(0);
    if (ch === "=" || ch === "+" || ch === "@" || ch === "\t" || ch === "\r") {
      return "'" + str;
    }
    if (ch === "-" && !/^-\d+(?:[.,]\d+)?$/.test(str)) {
      return "'" + str;
    }
    return str;
  }
  function getSheetLabel(month, year) {
    const m = Math.max(1, Math.min(12, Number(month) || 1));
    const yy = String((Number(year) || 2026) % 100).padStart(2, "0");
    return SHEET_PREFIXES[m] + yy;
  }
  function getMonthName(month) {
    return MONTHS_ID[Number(month)] || "Januari";
  }
  function parseQtyNumber(qty) {
    const s = String(qty == null ? "" : qty).trim().replace(",", ".");
    const m = s.match(/^-?\d+(?:\.\d+)?/);
    if (!m) return 0;
    const n = Number(m[0]);
    return Number.isFinite(n) && n > 0 ? n : 0;
  }
  function formatQtySum(val) {
    if (!Number.isFinite(val)) return "0";
    return Number.isInteger(val) ? String(val) : String(Number(val.toFixed(2)));
  }
  function formatDateIndo(dateStr) {
    const s = String(dateStr == null ? "" : dateStr).trim();
    if (!s) return "";
    let m = s.match(/^(\d{4})-(\d{1,2})-(\d{1,2})$/);
    if (m) {
      const y = Number(m[1]), mo = Number(m[2]), d = Number(m[3]);
      if (mo >= 1 && mo <= 12 && d >= 1 && d <= 31) {
        return String(d).padStart(2, "0") + " " + (MONTHS_ID[mo] || "") + " " + y;
      }
    }
    m = s.match(/^(\d{1,2})[\/\-](\d{1,2})[\/\-](\d{4})$/);
    if (m) {
      const d = Number(m[1]), mo = Number(m[2]), y = Number(m[3]);
      if (mo >= 1 && mo <= 12 && d >= 1 && d <= 31) {
        return String(d).padStart(2, "0") + " " + (MONTHS_ID[mo] || "") + " " + y;
      }
    }
    return s;
  }
  function formatDateDisplay(isoStr) {
    return formatDateIndo(isoStr);
  }
  function isStockRoomLabel(roomStr) {
    const r = String(roomStr == null ? "" : roomStr).trim().toUpperCase();
    return r === "" || r === "IT";
  }
  function buildExcelBatches(list) {
    const batches = [];
    let currentBatch = null;
    let currentItem = null;
    let nextBatchNo = 1;

    (list || []).forEach(function (rec) {
      const recDate = String(rec.receivedDate || "").trim();
      const itemName = String(rec.itemName || "").trim();
      const qtyStr = String(rec.quantity || "").trim();
      const periodKey = String(rec.year || "") + "-" + String(rec.month || "");

      const isBackfillBatchDate = Boolean(
        currentBatch &&
        currentBatch.periodKey === periodKey &&
        !currentBatch.receivedDate &&
        recDate !== "" &&
        !itemName &&
        !qtyStr
      );

      const needNewBatch = Boolean(
        !currentBatch ||
        currentBatch.periodKey !== periodKey ||
        (recDate !== "" && !isBackfillBatchDate)
      );

      if (needNewBatch) {
        currentBatch = {
          batchNo: nextBatchNo++,
          year: Number(rec.year) || selectedYear,
          month: Number(rec.month) || 1,
          sheetName: rec.sheetName || getSheetLabel(rec.month, rec.year),
          periodKey: periodKey,
          receivedDate: recDate,
          items: [],
          lastRecordId: rec.id
        };
        batches.push(currentBatch);
        currentItem = {
          itemName: itemName || "(Tanpa Nama Barang)",
          quantity: qtyStr,
          unitTotal: parseQtyNumber(qtyStr),
          rows: [rec],
          batch: currentBatch,
          lastRecordId: rec.id
        };
        currentBatch.items.push(currentItem);
      } else if (itemName !== "" || qtyStr !== "" || !currentItem) {
        currentItem = {
          itemName: itemName || "(Tanpa Nama Barang)",
          quantity: qtyStr,
          unitTotal: parseQtyNumber(qtyStr),
          rows: [rec],
          batch: currentBatch,
          lastRecordId: rec.id
        };
        currentBatch.items.push(currentItem);
      } else {
        if (isBackfillBatchDate) {
          currentBatch.receivedDate = recDate;
        }
        currentItem.rows.push(rec);
        currentItem.lastRecordId = rec.id;
      }

      if (currentBatch) currentBatch.lastRecordId = rec.id;
    });

    batches.forEach(function (batch) {
      batch.items.forEach(function (ig) {
        let installedCount = 0;
        let pendingRowCount = 0;
        ig.rows.forEach(function (r) {
          if (String(r.installDate || "").trim()) installedCount += 1;
          else pendingRowCount += 1;
        });
        ig.installedCount = installedCount;
        ig.pendingRowCount = pendingRowCount;
        if (ig.unitTotal > 0) {
          ig.effectiveInstalled = Math.min(ig.unitTotal, installedCount);
          ig.effectiveRemaining = Math.max(0, ig.unitTotal - ig.effectiveInstalled);
          ig.unrecordedRemaining = Math.max(0, ig.unitTotal - ig.rows.length);
        } else {
          ig.effectiveInstalled = installedCount;
          ig.effectiveRemaining = pendingRowCount;
          ig.unrecordedRemaining = 0;
        }
      });
    });

    return batches;
  }
  function getTodayIso() {
    const d = new Date();
    return d.getFullYear() + "-" + String(d.getMonth() + 1).padStart(2, "0") + "-" + String(d.getDate()).padStart(2, "0");
  }
  function showNotice(msg) {
    noticeEl.textContent = msg;
    noticeEl.classList.add("show");
    window.clearTimeout(noticeTimer);
    noticeTimer = window.setTimeout(function () { noticeEl.classList.remove("show"); }, 3000);
  }
  async function copyTextToClipboard(text) {
    try {
      if (navigator.clipboard && navigator.clipboard.writeText) {
        await navigator.clipboard.writeText(text);
        return true;
      }
    } catch (e) {}
    const ta = document.createElement("textarea");
    ta.value = text;
    ta.style.position = "fixed";
    ta.style.left = "-9999px";
    document.body.appendChild(ta);
    ta.select();
    let ok = false;
    try { ok = document.execCommand("copy"); } catch (e) {}
    ta.remove();
    return ok;
  }

  // ===== Theme =====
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

  todayEl.textContent = new Intl.DateTimeFormat("id-ID", {
    weekday: "long", day: "numeric", month: "long", year: "numeric"
  }).format(new Date());

  // ===== Server Info & API =====
  function redirectToLogin() {
    try { sessionStorage.removeItem(CACHE_STORAGE_KEY); } catch (e) {}
    window.location.replace("/");
  }

  async function apiRequest(path, options) {
    const method = (options && options.method ? String(options.method) : "GET").toUpperCase();
    const mergedHeaders = Object.assign({}, (options && options.headers) || {});
    if (method === "POST" || method === "PUT" || method === "PATCH" || method === "DELETE") {
      mergedHeaders["X-Requested-With"] = "XMLHttpRequest";
      if (csrfToken) mergedHeaders["X-CSRF-TOKEN"] = csrfToken;
    }
    const res = await fetch(path, Object.assign({
      cache: method === "GET" ? "no-cache" : "no-store",
      credentials: "same-origin"
    }, options || {}, { headers: mergedHeaders }));

    if (res.status === 401) {
      redirectToLogin();
      throw new Error("Sesi telah berakhir. Mengarahkan ke halaman login...");
    }
    const etag = res.headers.get("ETag") || "";
    let payload = {};
    try { payload = await res.json(); } catch (e) {
      if (res.ok) throw new Error("Respons server tidak valid.");
    }
    if (!res.ok) throw new Error(payload.error || "Server mengembalikan status " + res.status + ".");
    if (payload && typeof payload === "object" && etag) {
      Object.defineProperty(payload, "_etag", { value: etag, enumerable: false });
    }
    return payload;
  }

  async function loadServerInfo() {
    try {
      const info = await apiRequest("/api/server-info");
      if (info && info.localUrl) {
        const shortHost = info.serverIp && info.port ? (info.serverIp + ":" + info.port) : info.localUrl;
        serverUrlPill.textContent = "Lokal Terproteksi · " + shortHost;
        serverUrlPill.dataset.copyUrl = String(info.localUrl).replace(/\/+$/, "") + "/";
        initServerAutoSleep(Number(info.sleepTimeoutMinutes) || 10);
      }
    } catch (e) {}
  }
  serverUrlPill.addEventListener("click", async function () {
    const target = serverUrlPill.dataset.copyUrl || (window.location.origin + "/");
    if (await copyTextToClipboard(target)) showNotice("Alamat server lokal disalin: " + target);
  });

  if (quickBackupBtn) {
    quickBackupBtn.addEventListener("click", async function () {
      quickBackupBtn.disabled = true;
      try {
        const res = await apiRequest("/api/consumables/backups", { method: "POST" });
        const fname = res && res.backup && res.backup.fileName ? res.backup.fileName : "snapshot";
        showNotice("Backup CSV tersimpan: " + fname);
      } catch (err) {
        showNotice("Gagal membuat backup: " + err.message);
      } finally {
        quickBackupBtn.disabled = false;
      }
    });
  }

  function readLocalSnapshot() {
    try {
      const raw = sessionStorage.getItem(CACHE_STORAGE_KEY);
      if (!raw) return null;
      const parsed = JSON.parse(raw);
      if (parsed && typeof parsed.etag === "string" && Array.isArray(parsed.items)) return parsed;
    } catch (e) {}
    return null;
  }
  function writeLocalSnapshot(etag, list) {
    if (!etag || !Array.isArray(list)) return;
    try {
      const s = JSON.stringify({ etag: etag, items: list });
      if (s.length <= 2 * 1024 * 1024) sessionStorage.setItem(CACHE_STORAGE_KEY, s);
    } catch (e) {}
  }

  async function fetchItemsConditional(knownEtag) {
    const headers = knownEtag ? { "If-None-Match": knownEtag } : {};
    const res = await fetch("/api/consumables/items", { cache: "no-store", credentials: "same-origin", headers: headers });
    if (res.status === 401) {
      redirectToLogin();
      throw new Error("Sesi telah berakhir.");
    }
    const etag = res.headers.get("ETag") || "";
    if (res.status === 304 || (knownEtag && etag && etag === knownEtag)) {
      return { notModified: true, etag: etag || knownEtag, items: null };
    }
    let payload = {};
    try { payload = await res.json(); } catch (e) {
      if (res.ok) throw new Error("Respons server tidak berisi JSON yang valid.");
    }
    if (!res.ok) throw new Error(payload.error || "Server mengembalikan status " + res.status + ".");
    return { notModified: false, etag: etag, items: Array.isArray(payload.items) ? payload.items : [] };
  }

  function applyServerItems(rawList, nextEtag) {
    items = Array.isArray(rawList) ? rawList : [];
    lastEtag = typeof nextEtag === "string" ? nextEtag : "";
    lastCheckAt = Date.now();
    writeLocalSnapshot(lastEtag, items);
    syncSuggestions();
  }

  async function loadItems(showError, silent, force) {
    if (itemsRequestInFlight) return;
    if (!force && silent && itemsLoadedOnce && (Date.now() - lastCheckAt) < 3000) return;
    itemsRequestInFlight = true;
    if (!silent) quickSyncBtn.classList.add("is-syncing");
    try {
      if (!itemsLoadedOnce) {
        const snap = readLocalSnapshot();
        if (snap && snap.items.length > 0) {
          lastEtag = snap.etag;
          items = snap.items;
          itemsLoadedOnce = true;
          syncSuggestions();
          render();
          storageStatusEl.textContent = "Memuat cepat dari cache lokal · memvalidasi server...";
        }
      }
      let fetched = null;
      if (prefetchedPromise) {
        const pending = prefetchedPromise;
        prefetchedPromise = null;
        fetched = await pending;
      }
      if (!fetched) {
        fetched = await fetchItemsConditional((!force && itemsLoadedOnce) ? lastEtag : "");
      }
      lastCheckAt = Date.now();
      if (!fetched.notModified) {
        const changed = !itemsLoadedOnce || !lastEtag || fetched.etag !== lastEtag;
        const firstLoad = !itemsLoadedOnce;
        itemsLoadedOnce = true;
        if (changed) {
          applyServerItems(fetched.items, fetched.etag);
          render();
          if (!firstLoad && silent && !fetched.fromSnapshot) {
            showNotice("Data barang habis pakai diperbarui otomatis dari server.");
          }
        }
      } else {
        itemsLoadedOnce = true;
      }
      const time = new Date().toLocaleTimeString("id-ID", { hour: "2-digit", minute: "2-digit", second: "2-digit" });
      storageStatusEl.textContent = "Database CSV (pengendalianbaranghabispakai.csv) · sinkron " + time;
    } catch (err) {
      storageStatusEl.textContent = "Koneksi server bermasalah, mencoba lagi...";
      if (showError) showNotice("Gagal memuat data. " + err.message);
    } finally {
      itemsRequestInFlight = false;
      quickSyncBtn.classList.remove("is-syncing");
    }
  }

  quickSyncBtn.addEventListener("click", function () { loadItems(true, false, true); });

  // ===== Autocomplete Suggestions =====
  function syncSuggestions() {
    const roomSet = new Set(SUGGESTED_ROOMS);
    const itemSet = new Set(SUGGESTED_ITEMS);
    items.forEach(function (it) {
      if (it.roomUnit) roomSet.add(String(it.roomUnit).trim());
      if (it.itemName) itemSet.add(String(it.itemName).trim());
    });
    const roomList = Array.from(roomSet).sort(function (a, b) { return a.localeCompare(b, "id"); });
    const itemList = Array.from(itemSet).sort(function (a, b) { return a.localeCompare(b, "id"); });
    document.getElementById("roomUnitSuggestions").innerHTML = roomList.map(function (r) {
      return '<option value="' + safeText(r) + '"></option>';
    }).join("");
    document.getElementById("itemNameSuggestions").innerHTML = itemList.map(function (n) {
      return '<option value="' + safeText(n) + '"></option>';
    }).join("");
  }

  // ===== Rendering =====
  function getAvailableYears() {
    const currentYear = new Date().getFullYear();
    const set = new Set([currentYear - 1, currentYear, currentYear + 1, 2026]);
    items.forEach(function (it) {
      const y = Number(it.year);
      if (y >= 2000 && y <= 2099) set.add(y);
    });
    return Array.from(set).sort(function (a, b) { return b - a; });
  }

  function renderYearSelect() {
    const years = getAvailableYears();
    if (years.indexOf(selectedYear) === -1) years.push(selectedYear);
    years.sort(function (a, b) { return b - a; });
    const currentHtml = years.map(function (y) {
      return '<option value="' + y + '"' + (y === selectedYear ? " selected" : "") + ">" + y + "</option>";
    }).join("");
    if (yearSelect.innerHTML !== currentHtml) {
      yearSelect.innerHTML = currentHtml;
    }
    yearSelect.value = String(selectedYear);
  }

  function getItemsForYear(year) {
    return items.filter(function (it) { return Number(it.year) === Number(year); });
  }

  function getPeriodItems() {
    const yrItems = getItemsForYear(selectedYear);
    if (selectedMonth === 0) return yrItems;
    return yrItems.filter(function (it) { return Number(it.month) === Number(selectedMonth); });
  }

  function renderSheetTabs(yearItems) {
    const counts = new Array(13).fill(0);
    yearItems.forEach(function (it) {
      const m = Number(it.month);
      if (m >= 1 && m <= 12) counts[m] += 1;
    });

    let html = "";
    for (let m = 1; m <= 12; m++) {
      const label = getSheetLabel(m, selectedYear);
      const active = selectedMonth === m;
      const cnt = counts[m];
      html += '<button class="sheet-tab' + (active ? " is-active" : "") + '" type="button" role="tab" aria-selected="' + active + '" data-month-tab="' + m + '" title="' + MONTHS_ID[m] + " " + selectedYear + '">' +
        "<span>" + safeText(label) + "</span>" +
        '<span class="sheet-tab-count' + (cnt === 0 ? " is-zero" : "") + '">' + cnt + "</span>" +
        "</button>";
    }
    const allActive = selectedMonth === 0;
    html += '<button class="sheet-tab is-all' + (allActive ? " is-active" : "") + '" type="button" role="tab" aria-selected="' + allActive + '" data-month-tab="0" title="Tampilkan seluruh bulan tahun ' + selectedYear + '">' +
      "<span>Semua Bulan</span>" +
      '<span class="sheet-tab-count' + (yearItems.length === 0 ? " is-zero" : "") + '">' + yearItems.length + "</span>" +
      "</button>";

    monthSheetTabs.innerHTML = html;
    activeSheetBadge.textContent = selectedMonth === 0 ? ("Tahun " + selectedYear) : getSheetLabel(selectedMonth, selectedYear);
    sheetDocSub.textContent = "INSTALASI IT SIMRS TAHUN " + selectedYear;
    sheetDocMonth.textContent = selectedMonth === 0
      ? ("BULAN : SEMUA BULAN (" + selectedYear + ")")
      : ("BULAN : " + getMonthName(selectedMonth).toUpperCase());
  }

  function summarizeBatchStats(list) {
    const batches = buildExcelBatches(list);
    let itemCount = 0;
    let totalUnits = 0;
    let installedUnits = 0;
    let pendingUnits = 0;
    batches.forEach(function (batch) {
      batch.items.forEach(function (ig) {
        itemCount += 1;
        if (ig.unitTotal > 0) {
          totalUnits += ig.unitTotal;
          installedUnits += ig.effectiveInstalled;
          pendingUnits += ig.effectiveRemaining;
        } else {
          installedUnits += ig.installedCount;
          pendingUnits += ig.pendingRowCount;
        }
      });
    });
    return {
      batches: batches,
      itemCount: itemCount,
      totalUnits: totalUnits,
      installedUnits: installedUnits,
      pendingUnits: pendingUnits
    };
  }

  function renderMetrics(periodItems) {
    const summary = summarizeBatchStats(periodItems);
    const denom = summary.totalUnits > 0 ? summary.totalUnits : (summary.installedUnits + summary.pendingUnits);
    const pct = denom > 0 ? Math.round((summary.installedUnits / denom) * 100) : 0;

    document.getElementById("metricRows").textContent = String(summary.itemCount);
    document.getElementById("metricUnits").textContent = formatQtySum(summary.totalUnits);
    document.getElementById("metricInstalled").textContent = formatQtySum(summary.installedUnits);
    document.getElementById("metricPending").textContent = formatQtySum(summary.pendingUnits);

    const periodLabel = selectedMonth === 0 ? ("Tahun " + selectedYear) : (getMonthName(selectedMonth) + " " + selectedYear);
    document.getElementById("progressStripLabel").textContent = "Progres Pemasangan · " + periodLabel;
    document.getElementById("progressSummaryText").textContent = denom > 0
      ? (formatQtySum(summary.installedUnits) + " dari " + formatQtySum(denom) + " unit terpasang (" + pct + "%)")
      : "Belum ada data pada " + periodLabel;
    document.getElementById("installedBar").style.width = denom > 0 ? ((summary.installedUnits / denom) * 100).toFixed(1) + "%" : "0%";
    document.getElementById("pendingBar").style.width = denom > 0 ? ((summary.pendingUnits / denom) * 100).toFixed(1) + "%" : "0%";

    const curStatus = statusFilter.value;
    document.querySelectorAll("[data-status-card]").forEach(function (card) {
      const target = card.dataset.statusCard;
      card.classList.toggle("is-active", target === curStatus && card.dataset.tone !== "orange");
    });
  }

  function renderRoomFilterOptions(periodItems) {
    const prev = roomFilter.value;
    const rooms = Array.from(new Set(periodItems.map(function (it) {
      return String(it.roomUnit || "").trim();
    }).filter(Boolean))).sort(function (a, b) { return a.localeCompare(b, "id"); });
    roomFilter.innerHTML = '<option value="">Semua ruangan/unit</option>' + rooms.map(function (r) {
      return '<option value="' + safeText(r) + '">' + safeText(r) + "</option>";
    }).join("");
    if (prev && rooms.indexOf(prev) !== -1) roomFilter.value = prev;
    else roomFilter.value = "";
  }

  function getFilteredItemGroups(periodItems) {
    const batches = buildExcelBatches(periodItems);
    const q = searchInput.value.trim().toLocaleLowerCase("id");
    const roomVal = roomFilter.value;
    const statusVal = statusFilter.value;
    const keptGroups = [];

    batches.forEach(function (batch) {
      batch.items.forEach(function (ig) {
        const parentHay = [
          batch.sheetName,
          getMonthName(batch.month),
          batch.receivedDate,
          formatDateIndo(batch.receivedDate),
          ig.itemName,
          ig.quantity
        ].join(" ").toLocaleLowerCase("id");
        const matchesParentQuery = Boolean(q) && parentHay.indexOf(q) !== -1;

        const displayEntries = [];
        ig.rows.forEach(function (rec) {
          const rRoom = String(rec.roomUnit || "").trim();
          const hasInstall = Boolean(String(rec.installDate || "").trim());

          if (roomVal && rRoom !== roomVal) return;
          if (statusVal === "installed" && !hasInstall) return;
          if (statusVal === "pending" && hasInstall) return;
          if (q && !matchesParentQuery) {
            const rowHay = [
              rRoom, rec.installDate, formatDateIndo(rec.installDate), rec.notes
            ].join(" ").toLocaleLowerCase("id");
            if (rowHay.indexOf(q) === -1) return;
          }
          displayEntries.push({ isVirtualSlot: false, rec: rec, itemGroup: ig });
        });

        const canShowVirtual = ig.unrecordedRemaining > 0 &&
          statusVal !== "installed" &&
          (!roomVal || roomVal.toUpperCase() === "IT") &&
          (!q || matchesParentQuery || "stok it belum dipasang sisa".indexOf(q) !== -1);

        if (canShowVirtual) {
          displayEntries.push({ isVirtualSlot: true, remainingCount: ig.unrecordedRemaining, itemGroup: ig });
        }

        if (displayEntries.length > 0) {
          keptGroups.push({
            batch: batch,
            ig: ig,
            displayEntries: displayEntries
          });
        }
      });
    });

    if (sortKey !== "no" || sortDir !== "asc") {
      const dir = sortDir === "asc" ? 1 : -1;
      keptGroups.sort(function (a, b) {
        if (sortKey === "no") {
          return (a.batch.batchNo - b.batch.batchNo) * dir;
        }
        let va = "";
        let vb = "";
        if (sortKey === "receivedDate") {
          va = a.batch.receivedDate || "";
          vb = b.batch.receivedDate || "";
        } else if (sortKey === "itemName") {
          va = a.ig.itemName || "";
          vb = b.ig.itemName || "";
        } else if (sortKey === "roomUnit") {
          va = a.ig.rows[0] ? (a.ig.rows[0].roomUnit || "") : "";
          vb = b.ig.rows[0] ? (b.ig.rows[0].roomUnit || "") : "";
        } else if (sortKey === "installDate") {
          va = a.ig.rows[0] ? (a.ig.rows[0].installDate || "") : "";
          vb = b.ig.rows[0] ? (b.ig.rows[0].installDate || "") : "";
        }
        return va.localeCompare(vb, "id", { numeric: true }) * dir;
      });
    }

    return keptGroups;
  }

  function findRecordParentContext(id) {
    for (let i = 0; i < items.length; i++) {
      if (items[i].id === id) {
        const target = items[i];
        const sameMonth = items.filter(function (it) {
          return Number(it.year) === Number(target.year) && Number(it.month) === Number(target.month);
        });
        const batches = buildExcelBatches(sameMonth);
        for (let b = 0; b < batches.length; b++) {
          const batch = batches[b];
          for (let g = 0; g < batch.items.length; g++) {
            const ig = batch.items[g];
            if (ig.rows.some(function (r) { return r.id === id; })) {
              return { batch: batch, ig: ig, record: target };
            }
          }
        }
        return { batch: null, ig: null, record: target };
      }
    }
    return null;
  }

  function renderActiveFilterChips() {
    const chips = [];
    if (searchInput.value.trim()) {
      chips.push({ label: 'Cari: "' + searchInput.value.trim() + '"', clear: function () { searchInput.value = ""; } });
    }
    if (roomFilter.value) {
      chips.push({ label: "Ruangan: " + roomFilter.value, clear: function () { roomFilter.value = ""; } });
    }
    if (statusFilter.value) {
      chips.push({
        label: "Status: " + (statusFilter.value === "installed" ? "Sudah dipasang" : "Belum dipasang"),
        clear: function () { statusFilter.value = ""; }
      });
    }
    if (chips.length === 0) {
      activeFiltersBar.hidden = true;
      activeFiltersBar.innerHTML = "";
      return;
    }
    activeFiltersBar.hidden = false;
    activeFiltersBar.innerHTML = chips.map(function (c, i) {
      return '<span class="filter-chip">' + safeText(c.label) + ' <button type="button" data-clear-chip="' + i + '" aria-label="Hapus filter">×</button></span>';
    }).join("") + '<button class="topbar-chip-btn" type="button" id="resetAllFiltersBtn">✕ Reset Filter</button>';

    activeFiltersBar.querySelectorAll("[data-clear-chip]").forEach(function (btn) {
      btn.addEventListener("click", function () {
        const idx = Number(btn.dataset.clearChip);
        if (chips[idx]) { chips[idx].clear(); currentPage = 1; renderTableOnly(); }
      });
    });
    const resetBtn = document.getElementById("resetAllFiltersBtn");
    if (resetBtn) {
      resetBtn.addEventListener("click", function () {
        searchInput.value = "";
        roomFilter.value = "";
        statusFilter.value = "";
        currentPage = 1;
        renderTableOnly();
      });
    }
  }

  function renderSortIndicators() {
    document.querySelectorAll("[data-sort-indicator]").forEach(function (el) {
      const k = el.dataset.sortIndicator;
      el.textContent = k === sortKey ? (sortDir === "asc" ? "↑" : "↓") : "↕";
    });
  }

  function renderYearlyRecap(yearItems) {
    recapTitle.textContent = "Rekap Bulanan Tahun " + selectedYear;
    const stats = [];
    for (let m = 1; m <= 12; m++) {
      const mItems = yearItems.filter(function (it) { return Number(it.month) === m; });
      const s = summarizeBatchStats(mItems);
      stats.push({
        month: m,
        sheet: getSheetLabel(m, selectedYear),
        name: MONTHS_ID[m],
        rows: s.itemCount,
        units: s.totalUnits,
        installed: s.installedUnits,
        pending: s.pendingUnits
      });
    }

    let sumRows = 0, sumUnits = 0, sumInst = 0, sumPend = 0;
    yearlyRecapRows.innerHTML = stats.map(function (s, idx) {
      sumRows += s.rows;
      sumUnits += s.units;
      sumInst += s.installed;
      sumPend += s.pending;
      const isSelected = selectedMonth === s.month;
      return '<tr data-recap-month="' + s.month + '"' + (isSelected ? ' class="is-selected"' : "") + ">" +
        '<td class="col-center">' + (idx + 1) + "</td>" +
        '<td><strong>' + safeText(s.sheet) + "</strong></td>" +
        "<td>" + safeText(s.name) + "</td>" +
        '<td class="col-center">' + s.rows + "</td>" +
        '<td class="col-center"><strong>' + formatQtySum(s.units) + "</strong></td>" +
        '<td class="col-center recap-installed">' + formatQtySum(s.installed) + "</td>" +
        '<td class="col-center recap-pending">' + formatQtySum(s.pending) + "</td>" +
        "</tr>";
    }).join("");

    yearlyRecapFoot.innerHTML = "<tr>" +
      '<td colspan="3">TOTAL TAHUN ' + selectedYear + "</td>" +
      '<td class="col-center">' + sumRows + "</td>" +
      '<td class="col-center">' + formatQtySum(sumUnits) + "</td>" +
      '<td class="col-center">' + formatQtySum(sumInst) + "</td>" +
      '<td class="col-center">' + formatQtySum(sumPend) + "</td>" +
      "</tr>";
  }

  function renderTableOnly() {
    const periodItems = getPeriodItems();
    renderMetrics(periodItems);
    renderActiveFilterChips();
    renderSortIndicators();

    const groups = getFilteredItemGroups(periodItems);
    const totalGroups = groups.length;
    const totalUnitsFiltered = groups.reduce(function (acc, g) { return acc + g.ig.unitTotal; }, 0);

    if (totalGroups === 0) {
      tableRows.innerHTML = "";
      emptyState.hidden = false;
      tablePagination.hidden = true;
      const hasFilters = Boolean(searchInput.value.trim() || roomFilter.value || statusFilter.value);
      emptyTitle.textContent = hasFilters
        ? "Tidak ada catatan yang cocok dengan filter"
        : ("Belum ada catatan barang habis pakai untuk " + (selectedMonth === 0 ? ("Tahun " + selectedYear) : (getMonthName(selectedMonth) + " " + selectedYear)));
      emptyDesc.textContent = hasFilters
        ? "Coba ubah kata kunci pencarian atau tekan Reset Filter."
        : 'Klik "＋ Tambah Penerimaan" untuk mencatat barang baru, atau "↑ Import Excel / CSV" untuk mengimpor dari workbook multi-sheet.';
      resultCountEl.textContent = "0 jenis barang · 0 unit";
      return;
    }

    emptyState.hidden = true;
    const effectiveSize = pageSize === 0 ? totalGroups : pageSize;
    const totalPages = Math.max(1, Math.ceil(totalGroups / effectiveSize));
    if (currentPage > totalPages) currentPage = totalPages;
    const startIdx = (currentPage - 1) * effectiveSize;
    const pageGroups = groups.slice(startIdx, startIdx + effectiveSize);

    // Group consecutive ItemGroups sharing the same Batch on this page so batch rowspan never crosses page boundaries
    const batchSegments = [];
    pageGroups.forEach(function (g) {
      const prevSeg = batchSegments.length > 0 ? batchSegments[batchSegments.length - 1] : null;
      if (prevSeg && prevSeg.batch === g.batch) {
        prevSeg.groups.push(g);
        prevSeg.totalRows += g.displayEntries.length;
      } else {
        batchSegments.push({
          batch: g.batch,
          groups: [g],
          totalRows: g.displayEntries.length
        });
      }
    });

    const showSheetTag = selectedMonth === 0;
    const rowsHtml = [];

    batchSegments.forEach(function (seg) {
      const batch = seg.batch;
      const batchSpan = seg.totalRows;
      const recDateText = formatDateIndo(batch.receivedDate);
      const isLiteralDate = Boolean(batch.receivedDate) && recDateText === String(batch.receivedDate || "").trim() && !/^\d{4}-\d{2}-\d{2}$/.test(batch.receivedDate);
      let isFirstBatchRow = true;

      seg.groups.forEach(function (g) {
        const ig = g.ig;
        const itemSpan = g.displayEntries.length;
        const firstRealRec = ig.rows[0];
        let isFirstItemRow = true;

        g.displayEntries.forEach(function (entry) {
          const isBatchStart = isFirstBatchRow;
          let trClass = "";
          if (isBatchStart) trClass += " is-batch-start";
          if (entry.isVirtualSlot) {
            trClass += " is-virtual-slot";
          } else {
            const hasInst = Boolean(String(entry.rec.installDate || "").trim());
            if (!hasInst && isStockRoomLabel(entry.rec.roomUnit)) trClass += " is-stock-row";
          }

          let cells = "";

          if (isFirstBatchRow) {
            const spanAttr = batchSpan > 1 ? ' rowspan="' + batchSpan + '"' : "";
            cells += '<td class="cell-merged cell-batch-no"' + spanAttr + "><strong>" + batch.batchNo + "</strong>" +
              (showSheetTag ? '<div><span class="sheet-mini-tag">' + safeText(batch.sheetName) + "</span></div>" : "") +
            "</td>";
            cells += '<td class="cell-merged cell-batch-date"' + spanAttr + '><div class="merged-head-stack">' +
              '<span class="batch-date-text' + (isLiteralDate ? " is-literal" : "") + '">' + safeText(recDateText || "-") + "</span>" +
              '<button class="mini-add-btn is-batch" type="button" data-action="add-batch-item" data-after-id="' + safeText(batch.lastRecordId) + '" data-batch-no="' + batch.batchNo + '" data-month="' + batch.month + '" data-year="' + batch.year + '" data-received-date="' + safeText(batch.receivedDate || "") + '" title="Tambah barang lain di tanggal terima ini">＋ Barang</button>' +
            "</div></td>";
            isFirstBatchRow = false;
          }

          if (isFirstItemRow) {
            const itemSpanAttr = itemSpan > 1 ? ' rowspan="' + itemSpan + '"' : "";
            let stockBadgeHtml = "";
            if (ig.unitTotal > 0) {
              stockBadgeHtml = ig.effectiveRemaining === 0
                ? '<span class="stock-badge is-done">✓ Lengkap ' + formatQtySum(ig.unitTotal) + "/" + formatQtySum(ig.unitTotal) + "</span>"
                : '<span class="stock-badge is-remain">Terpasang ' + formatQtySum(ig.effectiveInstalled) + "/" + formatQtySum(ig.unitTotal) + " · Sisa " + formatQtySum(ig.effectiveRemaining) + "</span>";
            } else {
              stockBadgeHtml = '<span class="stock-badge is-done">' + ig.installedCount + " terpasang</span>";
            }
            const showPasangBtn = ig.effectiveRemaining > 0 || ig.unitTotal === 0;
            const pasangBtnHtml = showPasangBtn
              ? '<button class="mini-add-btn is-install" type="button" data-action="add-subrow" data-after-id="' + safeText(ig.lastRecordId) + '" data-item-name="' + safeText(ig.itemName) + '" data-quantity="' + safeText(ig.quantity || "") + '" data-remaining="' + formatQtySum(ig.effectiveRemaining) + '" data-month="' + batch.month + '" data-year="' + batch.year + '" title="Catat distribusi / pemasangan unit">＋ Pasang</button>'
              : "";

            cells += '<td class="cell-merged cell-item-name"' + itemSpanAttr + '><div class="merged-head-stack">' +
              '<button class="item-title-btn" type="button" data-action="detail" data-id="' + safeText(firstRealRec.id) + '">' + safeText(ig.itemName || "-") + "</button>" +
              '<div class="stock-meta">' + stockBadgeHtml + pasangBtnHtml + "</div>" +
            "</div></td>";
            cells += '<td class="cell-merged cell-item-qty"' + itemSpanAttr + '><span class="qty-pill">' + safeText(ig.quantity || "-") + "</span></td>";
            isFirstItemRow = false;
          }

          if (entry.isVirtualSlot) {
            cells += '<td><span class="slot-placeholder">Sisa ' + formatQtySum(entry.remainingCount) + ' unit (Stok IT / belum dipasang)</span></td>';
            cells += '<td><button class="mini-add-btn is-install" type="button" data-action="add-subrow" data-after-id="' + safeText(ig.lastRecordId) + '" data-item-name="' + safeText(ig.itemName) + '" data-quantity="' + safeText(ig.quantity || "") + '" data-remaining="' + formatQtySum(ig.effectiveRemaining) + '" data-month="' + batch.month + '" data-year="' + batch.year + '">＋ Pasang 1 unit</button></td>';
            cells += '<td><span class="slot-dash">-</span></td>';
            cells += '<td><div class="row-actions"><button class="icon-button install" type="button" data-action="add-subrow" data-after-id="' + safeText(ig.lastRecordId) + '" data-item-name="' + safeText(ig.itemName) + '" data-quantity="' + safeText(ig.quantity || "") + '" data-remaining="' + formatQtySum(ig.effectiveRemaining) + '" data-month="' + batch.month + '" data-year="' + batch.year + '" title="Catat pemasangan unit" aria-label="Catat pemasangan unit">✓</button></div></td>';
          } else {
            const it = entry.rec;
            const hasInstall = Boolean(String(it.installDate || "").trim());
            const installHtml = hasInstall
              ? '<span class="status-pill is-installed">' + safeText(formatDateIndo(it.installDate)) + "</span>"
              : '<span class="status-pill is-pending">Belum dipasang</span>';
            const roomDisplay = String(it.roomUnit || "").trim() || (hasInstall ? "-" : "Stok IT");
            const quickInstallBtn = !hasInstall
              ? '<button class="icon-button install" type="button" data-action="quick-install" data-id="' + safeText(it.id) + '" title="' + (isStockRoomLabel(it.roomUnit) ? "Pilih ruangan & tandai terpasang" : "Tandai dipasang hari ini") + '" aria-label="Tandai dipasang">✓</button>'
              : "";

            cells += '<td><span class="room-pill">' + safeText(roomDisplay) + "</span></td>";
            cells += "<td>" + installHtml + "</td>";
            cells += '<td class="notes-cell">' + safeText(it.notes || "-") + "</td>";
            cells += '<td><div class="row-actions">' +
              '<button class="icon-button" type="button" data-action="detail" data-id="' + safeText(it.id) + '" title="Lihat detail" aria-label="Lihat detail">👁</button>' +
              quickInstallBtn +
              '<button class="icon-button" type="button" data-action="edit" data-id="' + safeText(it.id) + '" title="Edit data" aria-label="Edit data">✎</button>' +
              '<button class="icon-button delete" type="button" data-action="delete" data-id="' + safeText(it.id) + '" title="Hapus data" aria-label="Hapus data">×</button>' +
            "</div></td>";
          }

          rowsHtml.push('<tr class="' + trClass.trim() + '">' + cells + "</tr>");
        });
      });
    });

    tableRows.innerHTML = rowsHtml.join("");
    resultCountEl.textContent = totalGroups + " jenis barang · " + formatQtySum(totalUnitsFiltered) + " unit";

    tablePagination.hidden = false;
    const endShow = Math.min(totalGroups, startIdx + effectiveSize);
    let pageButtons = "";
    if (totalPages > 1) {
      pageButtons += '<button class="page-tab" type="button" data-page="' + (currentPage - 1) + '"' + (currentPage === 1 ? " disabled" : "") + ">‹</button>";
      for (let p = 1; p <= totalPages; p++) {
        if (p === 1 || p === totalPages || Math.abs(p - currentPage) <= 1) {
          pageButtons += '<button class="page-tab' + (p === currentPage ? " is-active" : "") + '" type="button" data-page="' + p + '">' + p + "</button>";
        } else if (Math.abs(p - currentPage) === 2) {
          pageButtons += '<span class="page-tab">…</span>';
        }
      }
      pageButtons += '<button class="page-tab" type="button" data-page="' + (currentPage + 1) + '"' + (currentPage === totalPages ? " disabled" : "") + ">›</button>";
    }
    tablePagination.innerHTML =
      '<div class="pagination-left">' +
        '<span class="pagination-info">Menampilkan ' + (startIdx + 1) + "–" + endShow + " dari " + totalGroups + " jenis barang</span>" +
        '<select class="page-size-select" id="pageSizeSelect" aria-label="Jumlah jenis barang per halaman">' +
          '<option value="10"' + (pageSize === 10 ? " selected" : "") + ">10 / hal</option>" +
          '<option value="25"' + (pageSize === 25 ? " selected" : "") + ">25 / hal</option>" +
          '<option value="50"' + (pageSize === 50 ? " selected" : "") + ">50 / hal</option>" +
          '<option value="100"' + (pageSize === 100 ? " selected" : "") + ">100 / hal</option>" +
          '<option value="0"' + (pageSize === 0 ? " selected" : "") + ">Semua</option>" +
        "</select>" +
      "</div>" +
      (pageButtons ? '<div class="pagination-tabs">' + pageButtons + "</div>" : "");

    const sizeSel = document.getElementById("pageSizeSelect");
    if (sizeSel) {
      sizeSel.addEventListener("change", function () {
        pageSize = Number(sizeSel.value);
        currentPage = 1;
        try { localStorage.setItem(PAGE_SIZE_KEY, String(pageSize)); } catch (e) {}
        renderTableOnly();
      });
    }
    tablePagination.querySelectorAll("[data-page]").forEach(function (btn) {
      btn.addEventListener("click", function () {
        const nextP = Number(btn.dataset.page);
        if (nextP >= 1 && nextP <= totalPages) {
          currentPage = nextP;
          renderTableOnly();
        }
      });
    });
  }

  function render() {
    renderYearSelect();
    const yearItems = getItemsForYear(selectedYear);
    renderSheetTabs(yearItems);
    const periodItems = getPeriodItems();
    renderRoomFilterOptions(periodItems);
    renderTableOnly();
    renderYearlyRecap(yearItems);
  }

  // ===== Tab, Filter, Sort, KPI interactions =====
  yearSelect.addEventListener("change", function () {
    selectedYear = Number(yearSelect.value) || new Date().getFullYear();
    currentPage = 1;
    render();
  });

  monthSheetTabs.addEventListener("click", function (event) {
    const btn = event.target.closest("[data-month-tab]");
    if (!btn) return;
    selectedMonth = Number(btn.dataset.monthTab);
    currentPage = 1;
    render();
  });

  yearlyRecapRows.addEventListener("click", function (event) {
    const tr = event.target.closest("tr[data-recap-month]");
    if (!tr) return;
    selectedMonth = Number(tr.dataset.recapMonth);
    currentPage = 1;
    render();
    document.getElementById("monthlySheet").scrollIntoView({ behavior: "smooth", block: "start" });
  });

  document.querySelectorAll("[data-status-card]").forEach(function (card) {
    card.addEventListener("click", function () {
      const target = card.dataset.statusCard;
      statusFilter.value = (statusFilter.value === target && target !== "") ? "" : target;
      currentPage = 1;
      renderTableOnly();
    });
  });

  searchInput.addEventListener("input", function () { currentPage = 1; renderTableOnly(); });
  roomFilter.addEventListener("change", function () { currentPage = 1; renderTableOnly(); });
  statusFilter.addEventListener("change", function () { currentPage = 1; renderTableOnly(); });

  document.querySelectorAll(".th-sort").forEach(function (btn) {
    btn.addEventListener("click", function () {
      const k = btn.dataset.sortKey;
      if (sortKey === k) sortDir = sortDir === "asc" ? "desc" : "asc";
      else { sortKey = k; sortDir = "asc"; }
      renderTableOnly();
    });
  });

  // ===== Add / Edit Form Modal =====
  function setFieldVisible(groupId, visible) {
    const el = document.getElementById(groupId);
    if (el) el.classList.toggle("is-hidden-field", !visible);
  }

  function openFormModal(configOrItem) {
    let mode = "batch";
    let itemToEdit = null;
    let ctx = {};
    if (configOrItem && configOrItem.mode) {
      mode = configOrItem.mode;
      itemToEdit = configOrItem.item || null;
      ctx = configOrItem;
    } else if (configOrItem) {
      mode = "edit";
      itemToEdit = configOrItem;
    }

    const isEdit = mode === "edit" && Boolean(itemToEdit);
    const parentCtx = isEdit ? findRecordParentContext(itemToEdit.id) : null;
    const isSubRowEdit = isEdit && !String(itemToEdit.itemName || "").trim() && !String(itemToEdit.quantity || "").trim();
    const isBatchItemEdit = isEdit && !isSubRowEdit && !String(itemToEdit.receivedDate || "").trim();

    monthTouchedManually = isEdit || mode === "item" || mode === "subrow";
    document.getElementById("editId").value = isEdit ? itemToEdit.id : "";
    document.getElementById("formMode").value = mode;

    const defaultMonth = ctx.month ? Number(ctx.month) : (selectedMonth >= 1 && selectedMonth <= 12 ? selectedMonth : (new Date().getMonth() + 1));
    const defaultYear = ctx.year ? Number(ctx.year) : selectedYear;

    let insertAfterId = ctx.insertAfterId || "";
    if (!isEdit && mode === "batch" && !insertAfterId) {
      const samePeriod = items.filter(function (it) {
        return Number(it.year) === defaultYear && Number(it.month) === defaultMonth;
      });
      if (samePeriod.length > 0) insertAfterId = samePeriod[samePeriod.length - 1].id;
    }
    document.getElementById("insertAfterId").value = insertAfterId;

    const banner = document.getElementById("formContextBanner");
    const todayIso = getTodayIso();
    const todayParts = todayIso.split("-");
    const defaultDate = (Number(todayParts[0]) === defaultYear && Number(todayParts[1]) === defaultMonth)
      ? todayIso
      : (defaultYear + "-" + String(defaultMonth).padStart(2, "0") + "-01");

    document.getElementById("fieldMonth").value = String(isEdit ? itemToEdit.month : defaultMonth);
    document.getElementById("fieldYear").value = String(isEdit ? itemToEdit.year : defaultYear);

    if (mode === "item") {
      document.getElementById("formTitle").textContent = "Tambah Barang ke Batch #" + (ctx.batchNo || "");
      document.getElementById("formSubtitle").textContent = "Barang baru akan digabung pada Tanggal Terima yang sama.";
      document.getElementById("submitFormButton").textContent = "＋ Tambah ke Batch";
      banner.hidden = false;
      banner.innerHTML = "Menambah barang baru ke <strong>Batch #" + safeText(ctx.batchNo || "-") + "</strong> (Tgl Terima: <strong>" + safeText(formatDateIndo(ctx.receivedDate) || "-") + "</strong>).";

      setFieldVisible("fieldGroupMonth", false);
      setFieldVisible("fieldGroupYear", false);
      setFieldVisible("fieldGroupReceivedDate", false);
      setFieldVisible("fieldGroupItemName", true);
      setFieldVisible("fieldGroupQuantity", true);
      setFieldVisible("fieldGroupRoomUnit", true);
      setFieldVisible("fieldGroupInstallDate", true);
      setFieldVisible("fieldGroupNotes", true);

      document.getElementById("fieldReceivedDate").value = "";
      document.getElementById("fieldItemName").value = "";
      document.getElementById("fieldQuantity").value = "1";
      document.getElementById("fieldRoomUnit").value = "";
      document.getElementById("fieldInstallDate").value = "";
      document.getElementById("fieldNotes").value = "";
    } else if (mode === "subrow") {
      document.getElementById("formTitle").textContent = "Pasang / Distribusi Unit";
      document.getElementById("formSubtitle").textContent = "Catat ruangan dan tanggal pemasangan unit untuk barang ini.";
      document.getElementById("submitFormButton").textContent = "✓ Simpan Pemasangan";
      banner.hidden = false;
      banner.innerHTML = "Distribusi unit dari <strong>" + safeText(ctx.itemName || "-") + "</strong> (Total: <strong>" + safeText(ctx.quantity || "-") + "</strong>" + (ctx.remaining ? ", Sisa: <strong>" + safeText(ctx.remaining) + "</strong>" : "") + ").";

      setFieldVisible("fieldGroupMonth", false);
      setFieldVisible("fieldGroupYear", false);
      setFieldVisible("fieldGroupReceivedDate", false);
      setFieldVisible("fieldGroupItemName", false);
      setFieldVisible("fieldGroupQuantity", false);
      setFieldVisible("fieldGroupRoomUnit", true);
      setFieldVisible("fieldGroupInstallDate", true);
      setFieldVisible("fieldGroupNotes", true);

      document.getElementById("fieldReceivedDate").value = "";
      document.getElementById("fieldItemName").value = "";
      document.getElementById("fieldQuantity").value = "";
      document.getElementById("fieldRoomUnit").value = "";
      document.getElementById("fieldInstallDate").value = todayIso;
      document.getElementById("fieldNotes").value = "";
    } else if (isEdit) {
      document.getElementById("formTitle").textContent = isSubRowEdit ? "Edit Sub-Baris Distribusi" : "Edit Catatan Barang Habis Pakai";
      document.getElementById("formSubtitle").textContent = "Perbarui informasi catatan yang dipilih.";
      document.getElementById("submitFormButton").textContent = "✓ Simpan Perubahan";

      if (isSubRowEdit && parentCtx && parentCtx.ig) {
        banner.hidden = false;
        banner.innerHTML = "Sub-baris distribusi untuk <strong>" + safeText(parentCtx.ig.itemName) + "</strong> (Batch #" + parentCtx.batch.batchNo + ").";
      } else if (isBatchItemEdit && parentCtx && parentCtx.batch) {
        banner.hidden = false;
        banner.innerHTML = "Barang lanjutan dalam <strong>Batch #" + parentCtx.batch.batchNo + "</strong> (Tgl Terima: <strong>" + safeText(formatDateIndo(parentCtx.batch.receivedDate) || "-") + "</strong>). Kosongkan Tgl Terima agar tetap tergabung.";
      } else {
        banner.hidden = true;
      }

      setFieldVisible("fieldGroupMonth", true);
      setFieldVisible("fieldGroupYear", true);
      setFieldVisible("fieldGroupReceivedDate", !isSubRowEdit);
      setFieldVisible("fieldGroupItemName", !isSubRowEdit);
      setFieldVisible("fieldGroupQuantity", !isSubRowEdit);
      setFieldVisible("fieldGroupRoomUnit", true);
      setFieldVisible("fieldGroupInstallDate", true);
      setFieldVisible("fieldGroupNotes", true);

      document.getElementById("fieldReceivedDate").value = itemToEdit.receivedDate || "";
      document.getElementById("fieldItemName").value = itemToEdit.itemName || "";
      document.getElementById("fieldQuantity").value = itemToEdit.quantity || "";
      document.getElementById("fieldRoomUnit").value = ctx.prefillRoom !== undefined ? ctx.prefillRoom : (itemToEdit.roomUnit || "");
      document.getElementById("fieldInstallDate").value = ctx.prefillInstallDate !== undefined ? ctx.prefillInstallDate : (itemToEdit.installDate || "");
      document.getElementById("fieldNotes").value = itemToEdit.notes || "";
    } else {
      document.getElementById("formTitle").textContent = "Tambah Penerimaan Barang (Batch Baru)";
      document.getElementById("formSubtitle").textContent = "Kolom bertanda * wajib diisi.";
      document.getElementById("submitFormButton").textContent = "＋ Simpan Penerimaan";
      banner.hidden = true;

      setFieldVisible("fieldGroupMonth", true);
      setFieldVisible("fieldGroupYear", true);
      setFieldVisible("fieldGroupReceivedDate", true);
      setFieldVisible("fieldGroupItemName", true);
      setFieldVisible("fieldGroupQuantity", true);
      setFieldVisible("fieldGroupRoomUnit", true);
      setFieldVisible("fieldGroupInstallDate", true);
      setFieldVisible("fieldGroupNotes", true);

      document.getElementById("fieldReceivedDate").value = defaultDate;
      document.getElementById("fieldItemName").value = "";
      document.getElementById("fieldQuantity").value = "1";
      document.getElementById("fieldRoomUnit").value = "";
      document.getElementById("fieldInstallDate").value = "";
      document.getElementById("fieldNotes").value = "";
    }

    document.getElementById("reqReceivedMark").hidden = mode !== "batch";
    formModal.hidden = false;
    document.body.style.overflow = "hidden";
    const focusEl = mode === "subrow" || isSubRowEdit
      ? document.getElementById("fieldRoomUnit")
      : document.getElementById("fieldItemName");
    window.setTimeout(function () { if (focusEl) focusEl.focus(); }, 30);
  }

  function closeFormModal() {
    formModal.hidden = true;
    document.body.style.overflow = "";
  }

  document.getElementById("openFormButton").addEventListener("click", function () { openFormModal({ mode: "batch" }); });
  document.getElementById("closeFormButton").addEventListener("click", closeFormModal);
  document.getElementById("cancelFormButton").addEventListener("click", closeFormModal);
  formModal.addEventListener("click", function (e) { if (e.target === formModal) closeFormModal(); });

  document.getElementById("fieldMonth").addEventListener("change", function () { monthTouchedManually = true; });
  document.getElementById("fieldYear").addEventListener("change", function () { monthTouchedManually = true; });
  document.getElementById("fieldReceivedDate").addEventListener("change", function () {
    if (monthTouchedManually) return;
    const m = String(this.value || "").match(/^(\d{4})-(\d{2})-\d{2}$/);
    if (m) {
      document.getElementById("fieldYear").value = String(Number(m[1]));
      document.getElementById("fieldMonth").value = String(Number(m[2]));
    }
  });
  document.querySelectorAll("[data-fill-today]").forEach(function (btn) {
    btn.addEventListener("click", function () {
      const target = document.getElementById(btn.dataset.fillToday);
      if (target) {
        target.value = getTodayIso();
        target.dispatchEvent(new Event("change"));
      }
    });
  });

  bhpForm.addEventListener("submit", async function (event) {
    event.preventDefault();
    const id = document.getElementById("editId").value.trim();
    const mode = document.getElementById("formMode").value.trim() || "batch";
    const insertAfterId = document.getElementById("insertAfterId").value.trim();
    const month = Number(document.getElementById("fieldMonth").value);
    const year = Number(document.getElementById("fieldYear").value);
    const receivedDate = document.getElementById("fieldReceivedDate").value.trim();
    const itemName = document.getElementById("fieldItemName").value.trim();
    const quantity = document.getElementById("fieldQuantity").value.trim();
    const roomUnit = document.getElementById("fieldRoomUnit").value.trim();
    const installDate = document.getElementById("fieldInstallDate").value.trim();
    const notes = document.getElementById("fieldNotes").value.trim();

    if (mode === "batch") {
      if (!receivedDate) { showNotice("Tanggal terima wajib diisi untuk batch baru."); document.getElementById("fieldReceivedDate").focus(); return; }
      if (!itemName) { showNotice("Nama barang wajib diisi."); document.getElementById("fieldItemName").focus(); return; }
      if (!quantity) { showNotice("Jumlah unit wajib diisi."); document.getElementById("fieldQuantity").focus(); return; }
    } else if (mode === "item") {
      if (!itemName) { showNotice("Nama barang wajib diisi."); document.getElementById("fieldItemName").focus(); return; }
      if (!quantity) { showNotice("Jumlah unit wajib diisi."); document.getElementById("fieldQuantity").focus(); return; }
    } else if (mode === "subrow") {
      if (!roomUnit && !installDate && !notes) { showNotice("Isi minimal Ruangan/Unit atau Tgl Pemasangan."); document.getElementById("fieldRoomUnit").focus(); return; }
    } else if (mode === "edit") {
      if (!itemName && !quantity && !roomUnit && !installDate && !notes) {
        showNotice("Data baris tidak boleh seluruhnya kosong.");
        return;
      }
    }

    const submitBtn = document.getElementById("submitFormButton");
    const prevLabel = submitBtn.textContent;
    submitBtn.disabled = true;
    submitBtn.textContent = "Menyimpan...";
    try {
      const payload = {
        id: id,
        insertMode: mode,
        insertAfterId: insertAfterId,
        year: year,
        month: month,
        receivedDate: receivedDate,
        itemName: itemName,
        quantity: quantity,
        roomUnit: roomUnit,
        installDate: installDate,
        notes: notes
      };
      const res = await apiRequest("/api/consumables/items", {
        method: "POST",
        headers: { "Content-Type": "application/json; charset=utf-8" },
        body: JSON.stringify(payload)
      });
      applyServerItems(res.items, res._etag);
      selectedYear = year;
      if (selectedMonth !== 0) selectedMonth = month;
      closeFormModal();
      render();
      showNotice(id ? "Perubahan data berhasil disimpan." : "Catatan berhasil disimpan ke " + getSheetLabel(month, year) + ".");
    } catch (err) {
      showNotice("Gagal menyimpan data: " + err.message);
    } finally {
      submitBtn.disabled = false;
      submitBtn.textContent = prevLabel;
    }
  });

  // ===== Table Row Actions =====
  tableRows.addEventListener("click", async function (event) {
    const btn = event.target.closest("[data-action]");
    if (!btn) return;
    const action = btn.dataset.action;

    if (action === "add-batch-item") {
      openFormModal({
        mode: "item",
        insertAfterId: btn.dataset.afterId || "",
        batchNo: btn.dataset.batchNo || "",
        receivedDate: btn.dataset.receivedDate || "",
        month: Number(btn.dataset.month),
        year: Number(btn.dataset.year)
      });
      return;
    }
    if (action === "add-subrow") {
      openFormModal({
        mode: "subrow",
        insertAfterId: btn.dataset.afterId || "",
        itemName: btn.dataset.itemName || "",
        quantity: btn.dataset.quantity || "",
        remaining: btn.dataset.remaining || "",
        month: Number(btn.dataset.month),
        year: Number(btn.dataset.year)
      });
      return;
    }

    const id = btn.dataset.id;
    const item = items.find(function (it) { return it.id === id; });
    if (!item) return;

    if (action === "detail") {
      openDetailModal(item);
    } else if (action === "edit") {
      openFormModal(item);
    } else if (action === "delete") {
      openDeleteModal(item);
    } else if (action === "quick-install") {
      if (isStockRoomLabel(item.roomUnit)) {
        openFormModal({
          mode: "edit",
          item: item,
          prefillRoom: "",
          prefillInstallDate: getTodayIso()
        });
        return;
      }
      btn.disabled = true;
      try {
        const updated = Object.assign({}, item, { installDate: getTodayIso() });
        const res = await apiRequest("/api/consumables/items", {
          method: "POST",
          headers: { "Content-Type": "application/json; charset=utf-8" },
          body: JSON.stringify(updated)
        });
        applyServerItems(res.items, res._etag);
        render();
        showNotice("Ditandai terpasang hari ini (" + formatDateIndo(updated.installDate) + ").");
      } catch (err) {
        showNotice("Gagal memperbarui tanggal pemasangan: " + err.message);
        btn.disabled = false;
      }
    }
  });

  // ===== Detail Modal =====
  function openDetailModal(item) {
    activeDetailItem = item;
    const pCtx = findRecordParentContext(item.id);
    const dispItemName = String(item.itemName || "").trim() || (pCtx && pCtx.ig ? pCtx.ig.itemName : "-");
    const dispQty = String(item.quantity || "").trim() || (pCtx && pCtx.ig ? pCtx.ig.quantity : "-");
    const dispRecDate = String(item.receivedDate || "").trim() || (pCtx && pCtx.batch ? pCtx.batch.receivedDate : "");
    const dispBatchNo = pCtx && pCtx.batch ? ("Batch #" + pCtx.batch.batchNo) : ("No " + (item.no || "-"));

    document.getElementById("detailSubtitle").textContent = "Sheet " + (item.sheetName || getSheetLabel(item.month, item.year)) + " · " + dispBatchNo;
    document.getElementById("detailBody").innerHTML =
      '<div class="detail-box full"><span>Nama Barang</span><strong>' + safeText(dispItemName) + "</strong></div>" +
      '<div class="detail-box"><span>Sheet / Periode</span><strong>' + safeText((item.sheetName || getSheetLabel(item.month, item.year)) + " (" + getMonthName(item.month) + " " + item.year + ")") + "</strong></div>" +
      '<div class="detail-box"><span>Jumlah Unit</span><strong>' + safeText(dispQty) + "</strong></div>" +
      '<div class="detail-box"><span>Tgl Terima</span><strong>' + safeText(formatDateIndo(dispRecDate) || "-") + "</strong></div>" +
      '<div class="detail-box"><span>Tgl Pemasangan</span><strong>' + safeText(formatDateIndo(item.installDate) || "Belum dipasang") + "</strong></div>" +
      '<div class="detail-box full"><span>Ruangan / Unit</span><strong>' + safeText(item.roomUnit || "Stok IT") + "</strong></div>" +
      '<div class="detail-box full"><span>Keterangan</span><strong>' + safeText(item.notes || "-") + "</strong></div>";
    detailModal.hidden = false;
    document.body.style.overflow = "hidden";
  }
  function closeDetailModal() {
    detailModal.hidden = true;
    document.body.style.overflow = "";
    activeDetailItem = null;
  }
  document.getElementById("closeDetailButton").addEventListener("click", closeDetailModal);
  detailModal.addEventListener("click", function (e) { if (e.target === detailModal) closeDetailModal(); });
  document.getElementById("detailCopyBtn").addEventListener("click", async function () {
    if (!activeDetailItem) return;
    const it = activeDetailItem;
    const pCtx = findRecordParentContext(it.id);
    const dispItemName = String(it.itemName || "").trim() || (pCtx && pCtx.ig ? pCtx.ig.itemName : "-");
    const dispQty = String(it.quantity || "").trim() || (pCtx && pCtx.ig ? pCtx.ig.quantity : "-");
    const dispRecDate = String(it.receivedDate || "").trim() || (pCtx && pCtx.batch ? pCtx.batch.receivedDate : "");
    const summary = [
      "CATATAN PENGENDALIAN BARANG HABIS PAKAI",
      "Periode: " + getMonthName(it.month) + " " + it.year + " (" + (it.sheetName || getSheetLabel(it.month, it.year)) + ")",
      "Tgl Terima: " + (formatDateIndo(dispRecDate) || "-"),
      "Nama Barang: " + dispItemName,
      "Jumlah Unit: " + dispQty,
      "Ruangan/Unit: " + (it.roomUnit || "Stok IT"),
      "Tgl Pemasangan: " + (formatDateIndo(it.installDate) || "Belum dipasang"),
      "Keterangan: " + (it.notes || "-")
    ].join("\n");
    if (await copyTextToClipboard(summary)) showNotice("Ringkasan barang disalin ke clipboard.");
  });
  document.getElementById("detailEditBtn").addEventListener("click", function () {
    const it = activeDetailItem;
    closeDetailModal();
    if (it) openFormModal(it);
  });
  document.getElementById("detailDeleteBtn").addEventListener("click", function () {
    const it = activeDetailItem;
    closeDetailModal();
    if (it) openDeleteModal(it);
  });

  // ===== Delete Modal =====
  function openDeleteModal(item) {
    pendingDeleteItem = item;
    const pCtx = findRecordParentContext(item.id);
    const dispItemName = String(item.itemName || "").trim() || (pCtx && pCtx.ig ? (pCtx.ig.itemName + " (Sub-baris)") : "-");
    const dispQty = String(item.quantity || "").trim() || (pCtx && pCtx.ig ? pCtx.ig.quantity : "-");
    document.getElementById("deleteConfirmError").hidden = true;
    document.getElementById("deleteConfirmDetails").innerHTML =
      "<strong>" + safeText(dispItemName) + "</strong><br>" +
      "Periode: " + safeText(getMonthName(item.month) + " " + item.year) + " · Jumlah: " + safeText(dispQty) + "<br>" +
      "Ruangan/Unit: " + safeText(item.roomUnit || "Stok IT");
    deleteConfirmModal.hidden = false;
    document.body.style.overflow = "hidden";
    document.getElementById("confirmDeleteButton").focus();
  }
  function closeDeleteModal() {
    if (deleteInProgress) return;
    deleteConfirmModal.hidden = true;
    document.body.style.overflow = "";
    pendingDeleteItem = null;
  }
  document.getElementById("cancelDeleteButton").addEventListener("click", closeDeleteModal);
  deleteConfirmModal.addEventListener("click", function (e) { if (e.target === deleteConfirmModal) closeDeleteModal(); });
  document.getElementById("confirmDeleteButton").addEventListener("click", async function () {
    if (!pendingDeleteItem || deleteInProgress) return;
    deleteInProgress = true;
    const btn = this;
    btn.disabled = true;
    btn.textContent = "Menghapus...";
    try {
      const res = await apiRequest("/api/consumables/items/" + encodeURIComponent(pendingDeleteItem.id), { method: "DELETE" });
      applyServerItems(res.items, res._etag);
      deleteInProgress = false;
      closeDeleteModal();
      render();
      showNotice("Catatan barang berhasil dihapus (auto-backup dibuat).");
    } catch (err) {
      const errEl = document.getElementById("deleteConfirmError");
      errEl.textContent = err.message;
      errEl.hidden = false;
    } finally {
      deleteInProgress = false;
      btn.disabled = false;
      btn.textContent = "Ya, hapus data";
    }
  });

  // ===== Import Excel (.xlsx multi-sheet) & CSV =====
  const importFileButton = document.getElementById("importFileButton");
  const importFileInput = document.getElementById("importFileInput");

  function formatFileSize(bytes) {
    const s = Number(bytes) || 0;
    if (s < 1024) return s + " B";
    if (s < 1024 * 1024) return (s / 1024).toFixed(1).replace(/\.0$/, "") + " KB";
    return (s / (1024 * 1024)).toFixed(2) + " MB";
  }

  function closeImportModal() {
    if (importBusy) return;
    importProgressModal.hidden = true;
    document.body.style.overflow = "";
  }
  document.getElementById("closeImportProgressButton").addEventListener("click", closeImportModal);
  document.getElementById("closeImportProgressIcon").addEventListener("click", closeImportModal);
  importProgressModal.addEventListener("click", function (e) { if (e.target === importProgressModal) closeImportModal(); });

  function startImportProgressUi(file) {
    const isXlsx = /\.xlsx$/i.test(file.name);
    const badge = document.getElementById("importFileBadge");
    const nameEl = document.getElementById("importProgressFileName");
    const metaEl = document.getElementById("importProgressFileMeta");
    const pctEl = document.getElementById("importProgressPercent");
    const barEl = document.getElementById("importProgressBar");
    const trackEl = document.getElementById("importProgressTrack");
    const statusEl = document.getElementById("importProgressStatus");
    const phaseEl = document.getElementById("importProgressPhase");
    const summaryEl = document.getElementById("importProgressSummary");
    const sheetsNote = document.getElementById("importSheetsNote");
    const errorEl = document.getElementById("importProgressError");
    const closeBtn = document.getElementById("closeImportProgressButton");
    const closeIcon = document.getElementById("closeImportProgressIcon");

    importBusy = true;
    badge.className = "import-file-badge";
    badge.textContent = isXlsx ? "XLSX" : "CSV";
    nameEl.textContent = file.name;
    metaEl.textContent = formatFileSize(file.size) + (isXlsx ? " • Excel Multi-Sheet" : " • Berkas CSV");
    pctEl.className = "import-percent-readout";
    barEl.className = "import-progress-fill";
    summaryEl.hidden = true;
    sheetsNote.hidden = true;
    errorEl.hidden = true;
    closeBtn.disabled = true;
    closeBtn.textContent = "Memproses...";
    closeIcon.disabled = true;

    function setPct(v, statusText, phaseText) {
      const c = Math.max(0, Math.min(100, Math.round(v)));
      barEl.style.width = c + "%";
      pctEl.textContent = c + "%";
      trackEl.setAttribute("aria-valuenow", String(c));
      if (statusText) statusEl.textContent = statusText;
      if (phaseText) phaseEl.textContent = phaseText;
    }
    setPct(10, "Membaca berkas...", "Tahap 1/3");
    importProgressModal.hidden = false;
    document.body.style.overflow = "hidden";

    return {
      setPct: setPct,
      complete: function (added, skipped, total, sheetsImported) {
        importBusy = false;
        setPct(100, added > 0 ? ("Impor selesai · " + added + " catatan baru ditambahkan") : "Selesai · Semua data sudah ada di database", "100% Selesai");
        badge.className = "import-file-badge is-done";
        badge.textContent = "✓";
        pctEl.className = "import-percent-readout is-done";
        barEl.className = "import-progress-fill is-done";
        document.getElementById("importAddedCount").textContent = String(added);
        document.getElementById("importSkippedCount").textContent = String(skipped);
        document.getElementById("importTotalCount").textContent = String(total);
        summaryEl.hidden = false;
        if (Array.isArray(sheetsImported) && sheetsImported.length > 0) {
          sheetsNote.textContent = "Sheet / periode terbaca (" + sheetsImported.length + "): " + sheetsImported.join(", ");
          sheetsNote.hidden = false;
        }
        closeBtn.disabled = false;
        closeBtn.textContent = "Selesai";
        closeIcon.disabled = false;
        closeBtn.focus();
      },
      fail: function (msg) {
        importBusy = false;
        badge.className = "import-file-badge is-error";
        badge.textContent = "!";
        pctEl.className = "import-percent-readout is-error";
        barEl.className = "import-progress-fill is-error";
        statusEl.textContent = "Impor terhenti";
        phaseEl.textContent = "Gagal";
        errorEl.textContent = msg || "Gagal mengimpor berkas.";
        errorEl.hidden = false;
        closeBtn.disabled = false;
        closeBtn.textContent = "Tutup";
        closeIcon.disabled = false;
        closeBtn.focus();
      }
    };
  }

  function uploadConsumablesFile(file, onProgress, onProcessing) {
    return new Promise(function (resolve, reject) {
      const xhr = new XMLHttpRequest();
      const qMonth = selectedMonth >= 1 && selectedMonth <= 12 ? selectedMonth : (new Date().getMonth() + 1);
      const url = "/api/consumables/import?year=" + encodeURIComponent(selectedYear) +
        "&month=" + encodeURIComponent(qMonth) +
        "&filename=" + encodeURIComponent(file.name || "import.xlsx");
      xhr.open("POST", url, true);
      xhr.withCredentials = true;
      xhr.setRequestHeader("X-Requested-With", "XMLHttpRequest");
      if (csrfToken) xhr.setRequestHeader("X-CSRF-TOKEN", csrfToken);
      xhr.setRequestHeader("Content-Type", /\.xlsx$/i.test(file.name)
        ? "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
        : "text/csv; charset=utf-8");

      if (xhr.upload) {
        xhr.upload.onprogress = function (ev) {
          if (ev.lengthComputable && ev.total > 0) {
            onProgress(15 + Math.round((ev.loaded / ev.total) * 65));
          }
        };
        xhr.upload.onload = function () { onProcessing(); };
      }
      xhr.onload = function () {
        if (xhr.status === 401) {
          redirectToLogin();
          reject(new Error("Sesi telah berakhir."));
          return;
        }
        let payload = {};
        try { payload = JSON.parse(xhr.responseText || "{}"); } catch (e) {}
        if (xhr.status < 200 || xhr.status >= 300) {
          reject(new Error(payload.error || "Server mengembalikan status " + xhr.status + "."));
          return;
        }
        const etag = xhr.getResponseHeader("ETag") || "";
        if (payload && typeof payload === "object" && etag) {
          Object.defineProperty(payload, "_etag", { value: etag, enumerable: false });
        }
        resolve(payload);
      };
      xhr.onerror = function () { reject(new Error("Koneksi ke server terputus saat mengunggah berkas.")); };
      xhr.send(file);
    });
  }

  importFileButton.addEventListener("click", function () {
    importFileInput.value = "";
    importFileInput.click();
  });

  importFileInput.addEventListener("change", async function () {
    const file = importFileInput.files && importFileInput.files[0];
    if (!file) return;
    if (!/\.(xlsx|csv)$/i.test(file.name)) {
      showNotice("Mohon pilih berkas berformat Excel (.xlsx) atau CSV (.csv).");
      importFileInput.value = "";
      return;
    }
    if (file.size === 0) { showNotice("Berkas yang dipilih kosong."); return; }
    if (file.size > 10 * 1024 * 1024) { showNotice("Ukuran berkas maksimal 10 MB."); return; }

    const ui = startImportProgressUi(file);
    try {
      const result = await uploadConsumablesFile(
        file,
        function (pct) { ui.setPct(pct, "Mengunggah berkas ke server...", "Tahap 2/3"); },
        function () { ui.setPct(88, "Membaca sheet & mengecek duplikat...", "Tahap 3/3"); }
      );
      const prevIds = new Set(items.map(function (it) { return it.id; }));
      applyServerItems(result.items, result._etag);
      const added = Number(result.added) || 0;
      const skipped = Number(result.skipped) || 0;
      if (added > 0) {
        const firstNew = items.find(function (it) { return !prevIds.has(it.id); });
        if (firstNew && Number(firstNew.year) >= 2000 && Number(firstNew.month) >= 1 && Number(firstNew.month) <= 12) {
          selectedYear = Number(firstNew.year);
          selectedMonth = Number(firstNew.month);
          currentPage = 1;
        }
      }
      render();
      ui.complete(added, skipped, items.length, result.sheetsImported || []);
      if (added > 0) showNotice("Import berhasil: " + added + " catatan baru ditambahkan.");
      else if (skipped > 0) showNotice("Semua data (" + skipped + ") sudah ada di database.");
      else showNotice("Tidak ditemukan baris data baru untuk diimpor.");
    } catch (err) {
      ui.fail(err && err.message ? err.message : "Gagal memproses berkas.");
      showNotice("Gagal impor: " + (err && err.message ? err.message : ""));
    } finally {
      importFileInput.value = "";
    }
  });

  // ===== Pure Client-Side ZIP, Multi-Sheet XLSX, CSV, PDF & DOCX Export =====
  const ZIP_CRC_TABLE = (function () {
    const table = new Uint32Array(256);
    for (let i = 0; i < 256; i++) {
      let c = i;
      for (let j = 0; j < 8; j++) c = (c & 1) ? (0xedb88320 ^ (c >>> 1)) : (c >>> 1);
      table[i] = c >>> 0;
    }
    return table;
  }());

  function crc32Bytes(bytes) {
    let crc = 0xffffffff;
    for (let i = 0; i < bytes.length; i++) crc = ZIP_CRC_TABLE[(crc ^ bytes[i]) & 0xff] ^ (crc >>> 8);
    return (crc ^ 0xffffffff) >>> 0;
  }

  function createZipBlob(entries, mimeType) {
    const encoder = new TextEncoder();
    const localParts = [];
    const centralParts = [];
    let offset = 0;

    entries.forEach(function (entry) {
      const nameBytes = encoder.encode(entry.name);
      const dataBytes = entry.data instanceof Uint8Array ? entry.data : encoder.encode(String(entry.data));
      const crc = crc32Bytes(dataBytes);
      const size = dataBytes.length;

      const localHeader = new ArrayBuffer(30);
      const lv = new DataView(localHeader);
      lv.setUint32(0, 0x04034b50, true);
      lv.setUint16(4, 20, true);
      lv.setUint16(6, 0x0800, true);
      lv.setUint16(8, 0, true);
      lv.setUint16(10, 0, true);
      lv.setUint16(12, 0x5421, true);
      lv.setUint32(14, crc, true);
      lv.setUint32(18, size, true);
      lv.setUint32(22, size, true);
      lv.setUint16(26, nameBytes.length, true);
      lv.setUint16(28, 0, true);
      localParts.push(new Uint8Array(localHeader), nameBytes, dataBytes);

      const centralHeader = new ArrayBuffer(46);
      const cv = new DataView(centralHeader);
      cv.setUint32(0, 0x02014b50, true);
      cv.setUint16(4, 20, true);
      cv.setUint16(6, 20, true);
      cv.setUint16(8, 0x0800, true);
      cv.setUint16(10, 0, true);
      cv.setUint16(12, 0, true);
      cv.setUint16(14, 0x5421, true);
      cv.setUint32(16, crc, true);
      cv.setUint32(20, size, true);
      cv.setUint32(24, size, true);
      cv.setUint16(28, nameBytes.length, true);
      cv.setUint16(30, 0, true);
      cv.setUint16(32, 0, true);
      cv.setUint16(34, 0, true);
      cv.setUint16(36, 0, true);
      cv.setUint32(38, 0, true);
      cv.setUint32(42, offset, true);
      centralParts.push(new Uint8Array(centralHeader), nameBytes);
      offset += 30 + nameBytes.length + size;
    });

    let centralSize = 0;
    centralParts.forEach(function (p) { centralSize += p.length; });
    const eocd = new ArrayBuffer(22);
    const ev = new DataView(eocd);
    ev.setUint32(0, 0x06054b50, true);
    ev.setUint16(4, 0, true);
    ev.setUint16(6, 0, true);
    ev.setUint16(8, entries.length, true);
    ev.setUint16(10, entries.length, true);
    ev.setUint32(12, centralSize, true);
    ev.setUint32(16, offset, true);
    ev.setUint16(20, 0, true);

    return new Blob(localParts.concat(centralParts, [new Uint8Array(eocd)]), { type: mimeType });
  }

  function downloadBlob(blob, fileName) {
    const url = URL.createObjectURL(blob);
    const a = document.createElement("a");
    a.href = url;
    a.download = fileName;
    document.body.appendChild(a);
    a.click();
    a.remove();
    window.setTimeout(function () { URL.revokeObjectURL(url); }, 1000);
  }

  function buildMultiSheetXlsxBlob(year) {
    const yearItems = getItemsForYear(year);

    function inlineStrCell(ref, styleIdx, text) {
      return '<c r="' + ref + '" s="' + styleIdx + '" t="inlineStr"><is><t xml:space="preserve">' + xmlSafe(text) + "</t></is></c>";
    }
    function numCell(ref, styleIdx, num) {
      return '<c r="' + ref + '" s="' + styleIdx + '"><v>' + num + "</v></c>";
    }
    function emptyCell(ref, styleIdx) {
      return '<c r="' + ref + '" s="' + styleIdx + '"/>';
    }
    function qtyOrStrCell(ref, styleIdx, qtyStr) {
      const s = String(qtyStr || "").trim();
      return /^\d+(?:\.\d+)?$/.test(s) ? numCell(ref, styleIdx, s) : inlineStrCell(ref, styleIdx, s);
    }

    function buildSheetXmlFromList(sheetItems, subTitleText, includeSheetCol) {
      const batches = buildExcelBatches(sheetItems);
      const lastCol = includeSheetCol ? "H" : "G";
      const cols = includeSheetCol ? ["A", "B", "C", "D", "E", "F", "G", "H"] : ["A", "B", "C", "D", "E", "F", "G"];
      const headerLabels = includeSheetCol
        ? ["NO", "SHEET", "TGL TERIMA", "NAMA BARANG", "JUMLAH UNIT", "RUANGAN/UNIT", "TGL PEMASANGAN", "KETERANGAN"]
        : ["NO", "TGL TERIMA", "NAMA BARANG", "JUMLAH UNIT", "RUANGAN/UNIT", "TGL PEMASANGAN", "KETERANGAN"];

      const rowsXml = [];
      const merges = ["A1:" + lastCol + "1", "A2:" + lastCol + "2", "A3:" + lastCol + "3"];

      rowsXml.push('<row r="1" ht="24" customHeight="1">' + inlineStrCell("A1", 1, "CATATAN PENGENDALIAN BARANG HABIS PAKAI") + "</row>");
      rowsXml.push('<row r="2" ht="22" customHeight="1">' + inlineStrCell("A2", 2, "INSTALASI IT SIMRS TAHUN " + year) + "</row>");
      rowsXml.push('<row r="3" ht="20" customHeight="1">' + inlineStrCell("A3", 3, subTitleText) + "</row>");
      rowsXml.push('<row r="4" ht="10" customHeight="1"/>');
      rowsXml.push('<row r="5" ht="28" customHeight="1">' + headerLabels.map(function (lbl, ci) {
        return inlineStrCell(cols[ci] + "5", 4, lbl);
      }).join("") + "</row>");

      let rNum = 6;
      if (batches.length === 0) {
        for (let i = 0; i < 15; i++) {
          const rowCells = [numCell("A" + rNum, 6, i + 1)];
          for (let ci = 1; ci < cols.length; ci++) {
            const st = (includeSheetCol && (ci === 3 || ci === 5 || ci === 7)) || (!includeSheetCol && (ci === 2 || ci === 4 || ci === 6)) ? 7 : 6;
            rowCells.push(emptyCell(cols[ci] + rNum, st));
          }
          rowsXml.push('<row r="' + rNum + '" ht="19" customHeight="1">' + rowCells.join("") + "</row>");
          rNum += 1;
        }
      } else {
        batches.forEach(function (batch) {
          const batchStart = rNum;
          batch.items.forEach(function (ig) {
            const itemStart = rNum;
            const targetRows = Math.min(Math.max(ig.rows.length, ig.unitTotal, 1), 100);

            for (let k = 0; k < targetRows; k++) {
              const rec = ig.rows[k] || null;
              const isBatchFirst = rNum === batchStart;
              const isItemFirst = rNum === itemStart;
              const recRoom = rec ? String(rec.roomUnit || "").trim() : "";
              const recInst = rec ? formatDateIndo(rec.installDate) : "";
              const recNotes = rec ? String(rec.notes || "") : "";

              if (includeSheetCol) {
                rowsXml.push('<row r="' + rNum + '" ht="20" customHeight="1">' +
                  (isBatchFirst ? numCell("A" + rNum, 6, batch.batchNo) : emptyCell("A" + rNum, 6)) +
                  (isBatchFirst ? inlineStrCell("B" + rNum, 6, batch.sheetName) : emptyCell("B" + rNum, 6)) +
                  (isBatchFirst ? inlineStrCell("C" + rNum, 6, formatDateIndo(batch.receivedDate)) : emptyCell("C" + rNum, 6)) +
                  (isItemFirst ? inlineStrCell("D" + rNum, 7, ig.itemName || "") : emptyCell("D" + rNum, 7)) +
                  (isItemFirst ? qtyOrStrCell("E" + rNum, 6, ig.quantity) : emptyCell("E" + rNum, 6)) +
                  inlineStrCell("F" + rNum, 7, recRoom) +
                  inlineStrCell("G" + rNum, 6, recInst) +
                  inlineStrCell("H" + rNum, 7, recNotes) +
                "</row>");
              } else {
                rowsXml.push('<row r="' + rNum + '" ht="20" customHeight="1">' +
                  (isBatchFirst ? numCell("A" + rNum, 6, batch.batchNo) : emptyCell("A" + rNum, 6)) +
                  (isBatchFirst ? inlineStrCell("B" + rNum, 6, formatDateIndo(batch.receivedDate)) : emptyCell("B" + rNum, 6)) +
                  (isItemFirst ? inlineStrCell("C" + rNum, 7, ig.itemName || "") : emptyCell("C" + rNum, 7)) +
                  (isItemFirst ? qtyOrStrCell("D" + rNum, 6, ig.quantity) : emptyCell("D" + rNum, 6)) +
                  inlineStrCell("E" + rNum, 7, recRoom) +
                  inlineStrCell("F" + rNum, 6, recInst) +
                  inlineStrCell("G" + rNum, 7, recNotes) +
                "</row>");
              }
              rNum += 1;
            }

            const itemEnd = rNum - 1;
            if (itemEnd > itemStart) {
              if (includeSheetCol) {
                merges.push("D" + itemStart + ":D" + itemEnd);
                merges.push("E" + itemStart + ":E" + itemEnd);
              } else {
                merges.push("C" + itemStart + ":C" + itemEnd);
                merges.push("D" + itemStart + ":D" + itemEnd);
              }
            }
          });

          const batchEnd = rNum - 1;
          if (batchEnd > batchStart) {
            merges.push("A" + batchStart + ":A" + batchEnd);
            merges.push("B" + batchStart + ":B" + batchEnd);
            if (includeSheetCol) merges.push("C" + batchStart + ":C" + batchEnd);
          }
        });
      }

      const colsXml = includeSheetCol
        ? "<cols>" +
            '<col min="1" max="1" width="6" customWidth="1"/>' +
            '<col min="2" max="2" width="10" customWidth="1"/>' +
            '<col min="3" max="3" width="18" customWidth="1"/>' +
            '<col min="4" max="4" width="34" customWidth="1"/>' +
            '<col min="5" max="5" width="13" customWidth="1"/>' +
            '<col min="6" max="6" width="28" customWidth="1"/>' +
            '<col min="7" max="7" width="18" customWidth="1"/>' +
            '<col min="8" max="8" width="30" customWidth="1"/>' +
          "</cols>"
        : "<cols>" +
            '<col min="1" max="1" width="6" customWidth="1"/>' +
            '<col min="2" max="2" width="18" customWidth="1"/>' +
            '<col min="3" max="3" width="34" customWidth="1"/>' +
            '<col min="4" max="4" width="14" customWidth="1"/>' +
            '<col min="5" max="5" width="28" customWidth="1"/>' +
            '<col min="6" max="6" width="18" customWidth="1"/>' +
            '<col min="7" max="7" width="30" customWidth="1"/>' +
          "</cols>";

      return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>' +
        '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">' +
        colsXml +
        "<sheetData>" + rowsXml.join("") + "</sheetData>" +
        '<mergeCells count="' + merges.length + '">' + merges.map(function (ref) { return '<mergeCell ref="' + ref + '"/>'; }).join("") + "</mergeCells>" +
        '<pageSetup orientation="landscape" paperSize="9"/>' +
        "</worksheet>";
    }

    const stylesXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>' +
      '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">' +
      '<fonts count="5">' +
        '<font><sz val="11"/><color rgb="FF000000"/><name val="Calibri"/></font>' +
        '<font><b/><sz val="14"/><color rgb="FF000000"/><name val="Calibri"/></font>' +
        '<font><b/><sz val="13"/><color rgb="FF000000"/><name val="Calibri"/></font>' +
        '<font><b/><sz val="12"/><color rgb="FF000000"/><name val="Calibri"/></font>' +
        '<font><b/><sz val="11"/><color rgb="FF000000"/><name val="Calibri"/></font>' +
      "</fonts>" +
      '<fills count="3">' +
        '<fill><patternFill patternType="none"/></fill>' +
        '<fill><patternFill patternType="gray125"/></fill>' +
        '<fill><patternFill patternType="solid"><fgColor rgb="FFD6DCE5"/><bgColor indexed="64"/></patternFill></fill>' +
      "</fills>" +
      '<borders count="2">' +
        "<border><left/><right/><top/><bottom/><diagonal/></border>" +
        '<border><left style="thin"><color rgb="FF000000"/></left><right style="thin"><color rgb="FF000000"/></right><top style="thin"><color rgb="FF000000"/></top><bottom style="thin"><color rgb="FF000000"/></bottom><diagonal/></border>' +
      "</borders>" +
      '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>' +
      '<cellXfs count="8">' +
        '<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>' +
        '<xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1" applyAlignment="1"><alignment horizontal="center" vertical="center"/></xf>' +
        '<xf numFmtId="0" fontId="2" fillId="0" borderId="0" xfId="0" applyFont="1" applyAlignment="1"><alignment horizontal="center" vertical="center"/></xf>' +
        '<xf numFmtId="0" fontId="3" fillId="0" borderId="0" xfId="0" applyFont="1" applyAlignment="1"><alignment horizontal="center" vertical="center"/></xf>' +
        '<xf numFmtId="0" fontId="4" fillId="2" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="center" wrapText="1"/></xf>' +
        '<xf numFmtId="0" fontId="0" fillId="2" borderId="1" xfId="0" applyFill="1" applyBorder="1"/>' +
        '<xf numFmtId="0" fontId="0" fillId="0" borderId="1" xfId="0" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="center" wrapText="1"/></xf>' +
        '<xf numFmtId="0" fontId="0" fillId="0" borderId="1" xfId="0" applyBorder="1" applyAlignment="1"><alignment horizontal="left" vertical="center" wrapText="1"/></xf>' +
      "</cellXfs>" +
      "</styleSheet>";

    const sheetOverrides = [];
    const workbookSheets = [];
    const workbookRels = [];
    const zipEntries = [];

    // Sheet 1: MASTER
    sheetOverrides.push('<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>');
    workbookSheets.push('<sheet name="MASTER" sheetId="1" r:id="rId1"/>');
    workbookRels.push('<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>');
    zipEntries.push({ name: "xl/worksheets/sheet1.xml", data: buildSheetXmlFromList(yearItems, "REKAP MASTER JANUARI - DESEMBER " + year, true) });

    // Sheets 2..13: Jan..Des
    for (let m = 1; m <= 12; m++) {
      const idx = m + 1;
      const shName = getSheetLabel(m, year);
      const mItems = yearItems.filter(function (it) { return Number(it.month) === m; });
      sheetOverrides.push('<Override PartName="/xl/worksheets/sheet' + idx + '.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>');
      workbookSheets.push('<sheet name="' + xmlSafe(shName) + '" sheetId="' + idx + '" r:id="rId' + idx + '"/>');
      workbookRels.push('<Relationship Id="rId' + idx + '" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet' + idx + '.xml"/>');
      zipEntries.push({ name: "xl/worksheets/sheet" + idx + ".xml", data: buildSheetXmlFromList(mItems, "BULAN : " + MONTHS_ID[m].toUpperCase(), false) });
    }

    const contentTypes = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>' +
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">' +
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>' +
      '<Default Extension="xml" ContentType="application/xml"/>' +
      '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>' +
      '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>' +
      sheetOverrides.join("") + "</Types>";

    const rootRels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>' +
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">' +
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>' +
      "</Relationships>";

    const workbookXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>' +
      '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">' +
      "<sheets>" + workbookSheets.join("") + "</sheets></workbook>";

    const wbRelsXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>' +
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">' +
      workbookRels.join("") +
      '<Relationship Id="rId14" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>' +
      "</Relationships>";

    zipEntries.unshift(
      { name: "[Content_Types].xml", data: contentTypes },
      { name: "_rels/.rels", data: rootRels },
      { name: "xl/workbook.xml", data: workbookXml },
      { name: "xl/_rels/workbook.xml.rels", data: wbRelsXml },
      { name: "xl/styles.xml", data: stylesXml }
    );

    return createZipBlob(zipEntries, "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet");
  }

  function getScopedExportData() {
    const useMonth = exportScope === "month" && selectedMonth >= 1 && selectedMonth <= 12;
    const list = useMonth
      ? getItemsForYear(selectedYear).filter(function (it) { return Number(it.month) === selectedMonth; })
      : getItemsForYear(selectedYear);
    const label = useMonth ? (getMonthName(selectedMonth).toUpperCase() + " " + selectedYear) : ("SEMUA BULAN TAHUN " + selectedYear);
    const slug = useMonth ? getSheetLabel(selectedMonth, selectedYear) : ("Tahun-" + selectedYear);
    return { list: list, label: label, slug: slug, isSingleMonth: useMonth };
  }

  function exportCsvFile() {
    const scope = getScopedExportData();
    if (scope.list.length === 0) { showNotice("Belum ada data pada cakupan ekspor yang dipilih."); return; }
    function cell(v) { return '"' + protectCsvFormula(v).replace(/"/g, '""') + '"'; }
    const rows = [["No", "Sheet", "Tahun", "Bulan", "Tgl Terima", "Nama Barang", "Jumlah Unit", "Ruangan/Unit", "Tgl Pemasangan", "Keterangan", "ID"]];
    scope.list.forEach(function (it, idx) {
      rows.push([
        scope.isSingleMonth ? (idx + 1) : (it.no || idx + 1),
        it.sheetName || getSheetLabel(it.month, it.year),
        it.year, getMonthName(it.month), it.receivedDate || "", it.itemName || "",
        it.quantity || "", it.roomUnit || "", it.installDate || "", it.notes || "", it.id || ""
      ]);
    });
    const csv = "\ufeff" + rows.map(function (r) { return r.map(cell).join(","); }).join("\r\n");
    downloadBlob(new Blob([csv], { type: "text/csv;charset=utf-8" }), "pengendalianbaranghabispakai-" + scope.slug + ".csv");
    showNotice("File CSV berhasil diunduh (dilindungi anti-formula injection).");
  }

  function exportPdfDocument() {
    const scope = getScopedExportData();
    const batches = buildExcelBatches(scope.list);
    const bodyRows = [];

    if (batches.length === 0) {
      for (let i = 1; i <= 15; i++) {
        bodyRows.push('<tr><td class="c">' + i + "</td>" + (!scope.isSingleMonth ? "<td></td>" : "") + "<td>&nbsp;</td><td></td><td></td><td></td><td></td><td></td></tr>");
      }
    } else {
      batches.forEach(function (batch) {
        const batchRowInfos = [];
        batch.items.forEach(function (ig) {
          const targetRows = Math.min(Math.max(ig.rows.length, ig.unitTotal, 1), 60);
          for (let k = 0; k < targetRows; k++) {
            batchRowInfos.push({ ig: ig, rec: ig.rows[k] || null, itemSpan: k === 0 ? targetRows : 0 });
          }
        });
        const batchSpan = batchRowInfos.length;
        batchRowInfos.forEach(function (info, rIdx) {
          let tr = "<tr" + (rIdx === 0 ? ' class="batch-top"' : "") + ">";
          if (rIdx === 0) {
            const bAttr = batchSpan > 1 ? ' rowspan="' + batchSpan + '"' : "";
            tr += '<td class="c"' + bAttr + ">" + batch.batchNo + "</td>";
            if (!scope.isSingleMonth) tr += '<td class="c"' + bAttr + ">" + safeText(batch.sheetName) + "</td>";
            tr += '<td class="c"' + bAttr + ">" + safeText(formatDateIndo(batch.receivedDate)) + "</td>";
          }
          if (info.itemSpan > 0) {
            const iAttr = info.itemSpan > 1 ? ' rowspan="' + info.itemSpan + '"' : "";
            tr += "<td" + iAttr + ">" + safeText(info.ig.itemName || "") + "</td>";
            tr += '<td class="c"' + iAttr + ">" + safeText(info.ig.quantity || "") + "</td>";
          }
          const rec = info.rec;
          tr += "<td>" + safeText(rec ? (rec.roomUnit || "") : "") + "</td>";
          tr += '<td class="c">' + safeText(rec ? formatDateIndo(rec.installDate) : "") + "</td>";
          tr += "<td>" + safeText(rec ? (rec.notes || "") : "") + "</td>";
          tr += "</tr>";
          bodyRows.push(tr);
        });
      });
    }

    const html = '<!DOCTYPE html><html lang="id"><head><meta charset="UTF-8">' +
      "<title>Catatan Pengendalian Barang Habis Pakai - " + safeText(scope.label) + "</title><style>" +
      "@page{size:A4 landscape;margin:12mm}" +
      "*{box-sizing:border-box;-webkit-print-color-adjust:exact;print-color-adjust:exact}" +
      'body{margin:0;font-family:"Calibri","Segoe UI",Arial,sans-serif;color:#000;font-size:10pt;background:#fff}' +
      ".doc-head{text-align:center;margin-bottom:10px}" +
      ".doc-head h1{margin:0;font-size:14pt;font-weight:800;letter-spacing:.02em}" +
      ".doc-head h2{margin:2px 0 0;font-size:12.5pt;font-weight:800}" +
      ".doc-head h3{margin:3px 0 0;font-size:11.5pt;font-weight:800}" +
      "table{width:100%;border-collapse:collapse;border:1px solid #000}" +
      "thead{display:table-header-group}" +
      "th{padding:7px 6px;background:#d6dce5;border:1px solid #000;text-align:center;font-size:9.5pt;font-weight:800}" +
      "td{padding:5px 7px;border:1px solid #000;font-size:9.5pt;vertical-align:middle;word-break:break-word}" +
      "tr.batch-top td{border-top:1.5px solid #000}" +
      "td.c{text-align:center}" +
      ".foot{margin-top:10px;display:flex;justify-content:space-between;font-size:8pt;color:#444}" +
      "</style></head><body>" +
      '<div class="doc-head"><h1>CATATAN PENGENDALIAN BARANG HABIS PAKAI</h1><h2>INSTALASI IT SIMRS TAHUN ' + selectedYear + "</h2><h3>BULAN : " + safeText(scope.isSingleMonth ? getMonthName(selectedMonth).toUpperCase() : "SEMUA BULAN") + "</h3></div>" +
      "<table><thead><tr>" +
        '<th style="width:5%">NO</th>' +
        (!scope.isSingleMonth ? '<th style="width:8%">SHEET</th>' : "") +
        '<th style="width:14%">TGL TERIMA</th><th style="width:23%">NAMA BARANG</th><th style="width:9%">JUMLAH UNIT</th>' +
        '<th style="width:18%">RUANGAN/UNIT</th><th style="width:14%">TGL PEMASANGAN</th><th>KETERANGAN</th>' +
      "</tr></thead>" +
      "<tbody>" + bodyRows.join("") + "</tbody></table>" +
      '<div class="foot"><span>Sumber: database/pengendalianbaranghabispakai.csv</span><span>Total penerimaan: ' + batches.length + " batch · Dicetak " + safeText(new Date().toLocaleString("id-ID")) + "</span></div>" +
      "</body></html>";

    const win = window.open("", "_blank");
    if (!win) { showNotice("Popup diblokir. Izinkan popup untuk mencetak / Simpan PDF."); return; }
    let printed = false;
    function goPrint() { if (printed || win.closed) return; printed = true; win.focus(); win.print(); }
    win.addEventListener("load", goPrint, { once: true });
    win.document.open();
    win.document.write(html);
    win.document.close();
    window.setTimeout(goPrint, 700);
    showNotice('Pilih "Simpan sebagai PDF" pada dialog cetak.');
  }

  function exportWordDocument() {
    const scope = getScopedExportData();
    const batches = buildExcelBatches(scope.list);
    if (batches.length === 0) { showNotice("Belum ada data pada cakupan ekspor yang dipilih."); return; }
    const headers = scope.isSingleMonth
      ? ["NO", "TGL TERIMA", "NAMA BARANG", "JUMLAH UNIT", "RUANGAN/UNIT", "TGL PEMASANGAN", "KETERANGAN"]
      : ["NO", "SHEET", "TGL TERIMA", "NAMA BARANG", "JUMLAH UNIT", "RUANGAN/UNIT", "TGL PEMASANGAN", "KETERANGAN"];
    const widths = scope.isSingleMonth
      ? [700, 1750, 3800, 1300, 2900, 1950, 2998]
      : [620, 1100, 1650, 3450, 1200, 2650, 1850, 2878];
    const totalW = widths.reduce(function (a, b) { return a + b; }, 0);

    function wP(text, opts) {
      const o = opts || {};
      const jc = o.align ? '<w:jc w:val="' + o.align + '"/>' : "";
      const bold = o.bold ? "<w:b/>" : "";
      const sz = o.size || 19;
      return "<w:p><w:pPr>" + jc + '<w:spacing w:before="20" w:after="20"/></w:pPr>' +
        '<w:r><w:rPr><w:rFonts w:ascii="Calibri" w:hAnsi="Calibri"/>' + bold + '<w:sz w:val="' + sz + '"/><w:szCs w:val="' + sz + '"/></w:rPr>' +
        '<w:t xml:space="preserve">' + xmlSafe(text) + "</w:t></w:r></w:p>";
    }
    function wTc(text, w, opts) {
      const o = opts || {};
      const fill = o.fill ? '<w:shd w:val="clear" w:color="auto" w:fill="' + o.fill + '"/>' : "";
      const vMerge = o.vMerge === "restart"
        ? '<w:vMerge w:val="restart"/>'
        : (o.vMerge === "continue" ? "<w:vMerge/>" : "");
      return '<w:tc><w:tcPr><w:tcW w:w="' + w + '" w:type="dxa"/>' + vMerge + fill + '<w:vAlign w:val="center"/></w:tcPr>' + wP(text, o) + "</w:tc>";
    }

    const headRow = "<w:tr><w:trPr><w:tblHeader/><w:cantSplit/></w:trPr>" + headers.map(function (h, i) {
      return wTc(h, widths[i], { fill: "D6DCE5", bold: true, align: "center", size: 18 });
    }).join("") + "</w:tr>";

    const bodyRowsArr = [];
    batches.forEach(function (batch) {
      const batchRows = [];
      batch.items.forEach(function (ig) {
        const targetRows = Math.min(Math.max(ig.rows.length, ig.unitTotal, 1), 60);
        for (let k = 0; k < targetRows; k++) {
          batchRows.push({ ig: ig, rec: ig.rows[k] || null, itemStart: k === 0 });
        }
      });

      batchRows.forEach(function (info, bIdx) {
        const bMerge = bIdx === 0 ? "restart" : "continue";
        const iMerge = info.itemStart ? "restart" : "continue";
        const rec = info.rec;
        const cells = [];
        if (scope.isSingleMonth) {
          cells.push(wTc(bIdx === 0 ? String(batch.batchNo) : "", widths[0], { align: "center", size: 18, vMerge: bMerge }));
          cells.push(wTc(bIdx === 0 ? formatDateIndo(batch.receivedDate) : "", widths[1], { align: "center", size: 18, vMerge: bMerge }));
          cells.push(wTc(info.itemStart ? (info.ig.itemName || "") : "", widths[2], { align: "left", size: 18, vMerge: iMerge }));
          cells.push(wTc(info.itemStart ? (info.ig.quantity || "") : "", widths[3], { align: "center", size: 18, vMerge: iMerge }));
          cells.push(wTc(rec ? (rec.roomUnit || "") : "", widths[4], { align: "left", size: 18 }));
          cells.push(wTc(rec ? formatDateIndo(rec.installDate) : "", widths[5], { align: "center", size: 18 }));
          cells.push(wTc(rec ? (rec.notes || "") : "", widths[6], { align: "left", size: 18 }));
        } else {
          cells.push(wTc(bIdx === 0 ? String(batch.batchNo) : "", widths[0], { align: "center", size: 18, vMerge: bMerge }));
          cells.push(wTc(bIdx === 0 ? batch.sheetName : "", widths[1], { align: "center", size: 18, vMerge: bMerge }));
          cells.push(wTc(bIdx === 0 ? formatDateIndo(batch.receivedDate) : "", widths[2], { align: "center", size: 18, vMerge: bMerge }));
          cells.push(wTc(info.itemStart ? (info.ig.itemName || "") : "", widths[3], { align: "left", size: 18, vMerge: iMerge }));
          cells.push(wTc(info.itemStart ? (info.ig.quantity || "") : "", widths[4], { align: "center", size: 18, vMerge: iMerge }));
          cells.push(wTc(rec ? (rec.roomUnit || "") : "", widths[5], { align: "left", size: 18 }));
          cells.push(wTc(rec ? formatDateIndo(rec.installDate) : "", widths[6], { align: "center", size: 18 }));
          cells.push(wTc(rec ? (rec.notes || "") : "", widths[7], { align: "left", size: 18 }));
        }
        bodyRowsArr.push("<w:tr><w:trPr><w:cantSplit/></w:trPr>" + cells.join("") + "</w:tr>");
      });
    });

    const docXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>' +
      '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>' +
      wP("CATATAN PENGENDALIAN BARANG HABIS PAKAI", { bold: true, align: "center", size: 28 }) +
      wP("INSTALASI IT SIMRS TAHUN " + selectedYear, { bold: true, align: "center", size: 24 }) +
      wP("BULAN : " + (scope.isSingleMonth ? getMonthName(selectedMonth).toUpperCase() : "SEMUA BULAN"), { bold: true, align: "center", size: 22 }) +
      '<w:tbl><w:tblPr><w:tblW w:w="' + totalW + '" w:type="dxa"/><w:tblLayout w:type="fixed"/>' +
      '<w:tblBorders><w:top w:val="single" w:sz="6" w:color="000000"/><w:left w:val="single" w:sz="6" w:color="000000"/><w:bottom w:val="single" w:sz="6" w:color="000000"/><w:right w:val="single" w:sz="6" w:color="000000"/><w:insideH w:val="single" w:sz="4" w:color="000000"/><w:insideV w:val="single" w:sz="4" w:color="000000"/></w:tblBorders>' +
      '<w:tblCellMar><w:top w:w="70" w:type="dxa"/><w:left w:w="90" w:type="dxa"/><w:bottom w:w="70" w:type="dxa"/><w:right w:w="90" w:type="dxa"/></w:tblCellMar></w:tblPr>' +
      "<w:tblGrid>" + widths.map(function (w) { return '<w:gridCol w:w="' + w + '"/>'; }).join("") + "</w:tblGrid>" +
      headRow + bodyRowsArr.join("") + "</w:tbl>" +
      '<w:sectPr><w:pgSz w:w="16838" w:h="11906" w:orient="landscape"/><w:pgMar w:top="720" w:right="720" w:bottom="720" w:left="720"/></w:sectPr>' +
      "</w:body></w:document>";

    const ct = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>';
    const ctFixed = ct.replace("spreadsheetml.relationships", "relationships");
    const rels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>';
    const blob = createZipBlob([
      { name: "[Content_Types].xml", data: ctFixed },
      { name: "_rels/.rels", data: rels },
      { name: "word/document.xml", data: docXml }
    ], "application/vnd.openxmlformats-officedocument.wordprocessingml.document");
    downloadBlob(blob, "pengendalianbaranghabispakai-" + scope.slug + ".docx");
    showNotice("Dokumen Word (.docx) berhasil diunduh.");
  }

  function openExportModal() {
    const scopeMonthBtn = document.getElementById("scopeMonthBtn");
    const scopeYearBtn = document.getElementById("scopeYearBtn");
    if (selectedMonth >= 1 && selectedMonth <= 12) {
      scopeMonthBtn.disabled = false;
      scopeMonthBtn.textContent = getMonthName(selectedMonth) + " " + selectedYear + " (" + getSheetLabel(selectedMonth, selectedYear) + ")";
    } else {
      scopeMonthBtn.disabled = true;
      scopeMonthBtn.textContent = "Pilih tab bulan dahulu";
      exportScope = "year";
    }
    scopeYearBtn.textContent = "Semua Bulan (Tahun " + selectedYear + ")";
    document.querySelectorAll("[data-export-scope]").forEach(function (b) {
      b.classList.toggle("is-active", b.dataset.exportScope === exportScope);
    });
    exportModal.hidden = false;
    document.body.style.overflow = "hidden";
  }
  function closeExportModal() {
    exportModal.hidden = true;
    document.body.style.overflow = "";
  }
  document.getElementById("exportButton").addEventListener("click", openExportModal);
  document.getElementById("closeExportModalButton").addEventListener("click", closeExportModal);
  exportModal.addEventListener("click", function (e) { if (e.target === exportModal) closeExportModal(); });
  document.querySelectorAll("[data-export-scope]").forEach(function (btn) {
    btn.addEventListener("click", function () {
      if (btn.disabled) return;
      exportScope = btn.dataset.exportScope;
      document.querySelectorAll("[data-export-scope]").forEach(function (b) {
        b.classList.toggle("is-active", b.dataset.exportScope === exportScope);
      });
    });
  });
  exportModal.querySelector(".export-options").addEventListener("click", function (event) {
    const opt = event.target.closest("[data-export-format]");
    if (!opt) return;
    const fmt = opt.dataset.exportFormat;
    if (fmt === "xlsx") {
      const blob = buildMultiSheetXlsxBlob(selectedYear);
      downloadBlob(blob, "pengendalian-barang-habis-pakai-" + selectedYear + ".xlsx");
      showNotice("Workbook Excel Multi-Sheet (.xlsx) Tahun " + selectedYear + " berhasil diunduh.");
    } else if (fmt === "csv") {
      exportCsvFile();
    } else if (fmt === "pdf") {
      exportPdfDocument();
    } else if (fmt === "word") {
      exportWordDocument();
    }
    closeExportModal();
  });

  // ===== Manual Book Modal =====
  document.getElementById("manualBookButton").addEventListener("click", function () {
    manualBookModal.hidden = false;
    document.body.style.overflow = "hidden";
  });
  function closeManualModal() { manualBookModal.hidden = true; document.body.style.overflow = ""; }
  document.getElementById("closeManualBookButton").addEventListener("click", closeManualModal);
  manualBookModal.addEventListener("click", function (e) { if (e.target === manualBookModal) closeManualModal(); });

  // ===== Dock & Global Shortcuts =====
  (function setupDock() {
    const links = Array.from(document.querySelectorAll('.section-nav a[href^="#"]'));
    function setActive(hash) {
      links.forEach(function (a) { a.classList.toggle("is-active", a.getAttribute("href") === hash); });
    }
    setActive("#home");
    links.forEach(function (a) {
      a.addEventListener("click", function (ev) {
        const h = a.getAttribute("href");
        setActive(h);
        if (h === "#home") { ev.preventDefault(); window.scrollTo({ top: 0, behavior: "smooth" }); }
      });
    });
  }());

  function hasOpenModal() {
    return !formModal.hidden || !detailModal.hidden || !deleteConfirmModal.hidden ||
      !exportModal.hidden || !importProgressModal.hidden || !manualBookModal.hidden;
  }

  document.addEventListener("keydown", function (event) {
    if (event.key === "Escape") {
      if (!formModal.hidden) closeFormModal();
      else if (!detailModal.hidden) closeDetailModal();
      else if (!deleteConfirmModal.hidden) closeDeleteModal();
      else if (!exportModal.hidden) closeExportModal();
      else if (!importProgressModal.hidden && !importBusy) closeImportModal();
      else if (!manualBookModal.hidden) closeManualModal();
    } else if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === "k") {
      event.preventDefault();
      searchInput.focus();
      searchInput.select();
    } else if (event.key === "/" && !event.ctrlKey && !event.metaKey && !event.altKey) {
      const tag = document.activeElement && document.activeElement.tagName;
      if (tag !== "INPUT" && tag !== "TEXTAREA" && tag !== "SELECT" && !hasOpenModal()) {
        event.preventDefault();
        searchInput.focus();
      }
    }
  });

  // ===== App Lifecycle & Server-Side Auth =====
  let appStarted = false;
  function startApp() {
    if (appStarted) return;
    appStarted = true;
    syncSuggestions();
    render();
    loadServerInfo();
    loadItems(true);
    window.setInterval(function () { if (!document.hidden && !hasOpenModal()) loadItems(false, true); }, 10000);
    document.addEventListener("visibilitychange", function () { if (!document.hidden && !hasOpenModal()) loadItems(false, true); });
    window.addEventListener("focus", function () { if (!hasOpenModal()) loadItems(false, true); });
    window.addEventListener("online", function () { loadItems(false, true); });
  }

  let sleepWatcherStarted = false;
  let sleepTimerId = 0;
  let lastMousePingAt = 0;
  function initServerAutoSleep(minutes) {
    if (sleepWatcherStarted) return;
    sleepWatcherStarted = true;
    const ms = Math.max(1, Number(minutes) || 10) * 60 * 1000;
    let lastActivityAt = Date.now();
    let sleepTriggered = false;
    function triggerSleep() {
      if (sleepTriggered) return;
      sleepTriggered = true;
      window.clearTimeout(sleepTimerId);
      logoutAndNavigate("/?sleep=1");
    }
    function scheduleSleepCheck() {
      window.clearTimeout(sleepTimerId);
      if (sleepTriggered) return;
      const elapsed = Date.now() - lastActivityAt;
      if (elapsed >= ms) { triggerSleep(); return; }
      const delay = Math.max(500, Math.min(ms - elapsed, 30000));
      sleepTimerId = window.setTimeout(scheduleSleepCheck, delay);
    }
    function markActivity(fromMouseMove) {
      if (sleepTriggered) return;
      const now = Date.now();
      if ((now - lastActivityAt) >= ms) { triggerSleep(); return; }
      if (fromMouseMove && (now - lastMousePingAt) < 2000) return;
      if (fromMouseMove) lastMousePingAt = now;
      lastActivityAt = now;
    }
    ["pointerdown", "keydown", "wheel", "touchstart", "input"].forEach(function (ev) {
      window.addEventListener(ev, function () { markActivity(false); }, { passive: true, capture: true });
    });
    window.addEventListener("mousemove", function () { markActivity(true); }, { passive: true });
    document.addEventListener("visibilitychange", function () {
      if (!document.hidden && (Date.now() - lastActivityAt) >= ms) triggerSleep();
    });
    window.addEventListener("focus", function () {
      if ((Date.now() - lastActivityAt) >= ms) triggerSleep();
    });
    scheduleSleepCheck();
  }

  async function logoutAndNavigate(targetUrl) {
    try { sessionStorage.removeItem(CACHE_STORAGE_KEY); } catch (e) {}
    try {
      const hdrs = { "X-Requested-With": "XMLHttpRequest" };
      if (csrfToken) hdrs["X-CSRF-TOKEN"] = csrfToken;
      await fetch("/api/auth/logout", {
        method: "POST",
        credentials: "same-origin",
        cache: "no-store",
        headers: hdrs
      });
    } catch (e) {}
    window.location.replace(targetUrl);
  }
  const logoutBtn = document.getElementById("logoutBtn");
  const serverSleepBtn = document.getElementById("serverSleepBtn");
  if (logoutBtn) {
    logoutBtn.addEventListener("click", function () { logoutAndNavigate("/"); });
  }
  if (serverSleepBtn) {
    serverSleepBtn.addEventListener("click", function () { logoutAndNavigate("/?sleep=manual"); });
  }
  window.addEventListener("pageshow", function (ev) {
    if (ev.persisted) window.location.reload();
  });

  startApp();
}());
