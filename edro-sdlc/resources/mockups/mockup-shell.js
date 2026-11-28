/* ==========================================================================
   Generic Mockup Shell & Screen Controller (Zero Dependencies, file:// safe)
   Supports per-screen contextual sub-states, overlays/sheets, viewports & themes.
   ========================================================================== */

(function () {
  "use strict";

  const STORAGE_KEY = "edro_mockup_shell_prefs_v2";

  function safeReadPrefs() {
    try {
      return JSON.parse(localStorage.getItem(STORAGE_KEY) || "{}");
    } catch (_) {
      return {};
    }
  }

  function safeWritePrefs(prefs) {
    try {
      localStorage.setItem(STORAGE_KEY, JSON.stringify(prefs));
    } catch (_) {
      /* ignore when storage is unavailable */
    }
  }

  function parseHashParams(hashStr) {
    const clean = (hashStr || "").replace(/^#/, "");
    const params = {};
    if (!clean) return params;
    clean.split("&").forEach(function (pair) {
      const idx = pair.indexOf("=");
      if (idx > 0) {
        params[decodeURIComponent(pair.slice(0, idx))] = decodeURIComponent(
          pair.slice(idx + 1)
        );
      }
    });
    return params;
  }

  function buildHash(theme, state) {
    let hash = "#theme=" + encodeURIComponent(theme || "light");
    if (state) {
      hash += "&state=" + encodeURIComponent(state);
    }
    return hash;
  }

  /* ------------------------------------------------------------------------
     A. SHELL MODE (index.html)
     ------------------------------------------------------------------------ */
  function initShell() {
    const iframe = document.getElementById("mockup-iframe");
    const frame = document.getElementById("viewport-frame");
    const stage = document.getElementById("shell-stage");
    const metaLabel = document.getElementById("viewport-meta-label");
    const substateBar = document.getElementById("shell-substate-bar");
    const ALL_VIEWPORTS = ["mobile", "tablet", "desktop", "terminal", "fluid"];

    function getScreenButtons() {
      return Array.from(document.querySelectorAll(".shell-screen-btn"));
    }

    const screenButtons = getScreenButtons();
    const viewportButtons = Array.from(
      document.querySelectorAll("[data-viewport-btn]")
    );
    const appThemeButtons = Array.from(
      document.querySelectorAll("[data-app-theme-btn]")
    );
    const shellThemeButtons = Array.from(
      document.querySelectorAll("[data-shell-theme-btn]")
    );

    if (!iframe || !frame || screenButtons.length === 0) return;

    function parseAllowedList(raw) {
      if (!raw) return null;
      const list = raw
        .split(",")
        .map(function (v) {
          return v.trim().toLowerCase();
        })
        .filter(Boolean);
      return list.length > 0 ? list : null;
    }

    const projectAllowedViewports = parseAllowedList(
      document.body.getAttribute("data-allowed-viewports")
    );

    /**
     * Builds the viewport -> file map for a sidebar screen button.
     * Supports:
     *  - Per-viewport files: data-screen-mobile, data-screen-tablet, data-screen-desktop, data-screen-terminal, data-screen-fluid
     *  - Generic single file: data-screen + optional data-allowed-viewports
     */
    function getViewportMapForButton(btn) {
      const map = {};
      let hasExplicitPerViewport = false;

      ALL_VIEWPORTS.forEach(function (vp) {
        const specific = btn.getAttribute("data-screen-" + vp);
        if (specific) {
          map[vp] = specific;
          hasExplicitPerViewport = true;
        }
      });

      // Mobile APK screens automatically apply to Tablet unless overridden
      if (map.mobile && !map.tablet) {
        map.tablet = map.mobile;
      }

      const generic = btn.getAttribute("data-screen");
      if (generic) {
        const explicitAllowed = parseAllowedList(
          btn.getAttribute("data-allowed-viewports")
        );
        const allowed = explicitAllowed || projectAllowedViewports || ALL_VIEWPORTS;
        allowed.forEach(function (vp) {
          if (!map[vp]) {
            map[vp] = generic;
          }
        });
      } else if (!hasExplicitPerViewport) {
        return {};
      }

      if (projectAllowedViewports) {
        Object.keys(map).forEach(function (vp) {
          if (projectAllowedViewports.indexOf(vp) === -1) {
            delete map[vp];
          }
        });
      }

      return map;
    }

    const saved = safeReadPrefs();
    const defaultViewport =
      document.body.getAttribute("data-default-viewport") || "mobile";

    const current = {
      activeBtn: screenButtons[0],
      screen: "",
      viewport: saved.viewport || defaultViewport,
      shellTheme: saved.shellTheme || "dark",
      appTheme: saved.appTheme || "light",
      stateByScreen: {},
    };

    const viewportLabels = {
      mobile: "Mobile · 390 × 844",
      tablet: "Tablet · 768 × 1024",
      desktop: "Desktop · 1280 × 800",
      terminal: "Terminal / TUI · 860 × 540",
      fluid: "Fluid · 100%",
    };

    function persistPrefs() {
      safeWritePrefs({
        viewport: current.viewport,
        shellTheme: current.shellTheme,
        appTheme: current.appTheme,
      });
    }

    function sendToIframe(payload) {
      try {
        if (iframe.contentWindow) {
          iframe.contentWindow.postMessage(payload, "*");
        }
      } catch (_) {
        /* ignore */
      }
    }

    function applyShellTheme(theme) {
      current.shellTheme = theme;
      document.documentElement.setAttribute("data-theme", theme);
      shellThemeButtons.forEach(function (btn) {
        btn.classList.toggle(
          "is-active",
          btn.getAttribute("data-shell-theme-btn") === theme
        );
      });
      persistPrefs();
    }

    function applyAppTheme(theme) {
      current.appTheme = theme;
      appThemeButtons.forEach(function (btn) {
        btn.classList.toggle(
          "is-active",
          btn.getAttribute("data-app-theme-btn") === theme
        );
      });
      persistPrefs();
      sendToIframe({ type: "mockup:sync", theme: current.appTheme });
    }

    function applyViewport(viewport) {
      current.viewport = viewport;
      frame.setAttribute("data-viewport", viewport);
      if (stage) {
        stage.classList.toggle("is-fluid", viewport === "fluid");
      }
      viewportButtons.forEach(function (btn) {
        btn.classList.toggle(
          "is-active",
          btn.getAttribute("data-viewport-btn") === viewport
        );
      });
      if (metaLabel) {
        metaLabel.textContent = viewportLabels[viewport] || viewport;
      }
      persistPrefs();
    }

    function applyAllowedViewports(allowedList, preferredHint) {
      const effective = allowedList || projectAllowedViewports;
      let isCurrentAllowed = true;

      viewportButtons.forEach(function (btn) {
        const vp = btn.getAttribute("data-viewport-btn");
        const allowed = !effective || effective.indexOf(vp) !== -1;
        btn.disabled = !allowed;
        btn.setAttribute("aria-disabled", String(!allowed));
        if (vp === current.viewport && !allowed) {
          isCurrentAllowed = false;
        }
      });

      if (!isCurrentAllowed) {
        const fallback =
          preferredHint && (!effective || effective.indexOf(preferredHint) !== -1)
            ? preferredHint
            : effective && effective.length > 0
            ? effective[0]
            : defaultViewport;
        applyViewport(fallback);
      }
    }

    function applyAppThemeLock(lockedTheme) {
      appThemeButtons.forEach(function (btn) {
        const t = btn.getAttribute("data-app-theme-btn");
        const allowed = !lockedTheme || lockedTheme === t;
        btn.disabled = !allowed;
        btn.setAttribute("aria-disabled", String(!allowed));
        if (lockedTheme) {
          btn.classList.toggle("is-active", t === lockedTheme);
        } else {
          btn.classList.toggle("is-active", t === current.appTheme);
        }
      });
    }

    function findScreenButton(screenPath) {
      const normalized = (screenPath || "").split("#")[0].split("?")[0];
      return (
        screenButtons.find(function (btn) {
          const map = getViewportMapForButton(btn);
          return Object.keys(map).some(function (vp) {
            const target = map[vp];
            return target === normalized || target.endsWith("/" + normalized);
          });
        }) || null
      );
    }

    function selectButton(btn, shouldLoadIframe) {
      if (!btn) return;
      current.activeBtn = btn;
      screenButtons.forEach(function (b) {
        b.classList.toggle("is-active", b === btn);
      });

      const map = getViewportMapForButton(btn);
      const allowed = Object.keys(map);
      const hint = btn.getAttribute("data-viewport-hint");
      applyAllowedViewports(allowed, hint);

      const targetPath = map[current.viewport] || map[allowed[0]];
      if (shouldLoadIframe && targetPath) {
        loadScreenPath(targetPath);
      }
    }

    function loadScreenPath(screenPath) {
      if (!screenPath) return;
      current.screen = screenPath;
      const rememberedState = current.stateByScreen[screenPath] || "";
      iframe.src = screenPath + buildHash(current.appTheme, rememberedState);
    }

    function renderSubstates(states, activeState) {
      if (!substateBar) return;
      substateBar.innerHTML = "";
      if (!Array.isArray(states) || states.length === 0) return;

      states.forEach(function (item) {
        const btn = document.createElement("button");
        btn.type = "button";
        btn.className =
          "shell-substate-pill" +
          (item.key === activeState ? " is-active" : "");
        btn.textContent = item.label;
        btn.setAttribute("data-substate-key", item.key);
        btn.addEventListener("click", function () {
          current.stateByScreen[current.screen] = item.key;
          highlightSubstate(item.key);
          sendToIframe({
            type: "mockup:sync",
            theme: current.appTheme,
            state: item.key,
          });
        });
        substateBar.appendChild(btn);
      });
    }

    function highlightSubstate(activeKey) {
      if (!substateBar) return;
      substateBar
        .querySelectorAll("[data-substate-key]")
        .forEach(function (btn) {
          btn.classList.toggle(
            "is-active",
            btn.getAttribute("data-substate-key") === activeKey
          );
        });
    }

    screenButtons.forEach(function (btn) {
      btn.addEventListener("click", function () {
        selectButton(btn, true);
      });
    });

    viewportButtons.forEach(function (btn) {
      btn.addEventListener("click", function () {
        if (btn.disabled) return;
        const nextVp = btn.getAttribute("data-viewport-btn");
        applyViewport(nextVp);
        if (current.activeBtn) {
          const map = getViewportMapForButton(current.activeBtn);
          const nextPath = map[nextVp];
          if (nextPath && nextPath !== current.screen) {
            loadScreenPath(nextPath);
          }
        }
      });
    });

    appThemeButtons.forEach(function (btn) {
      btn.addEventListener("click", function () {
        if (btn.disabled) return;
        applyAppTheme(btn.getAttribute("data-app-theme-btn"));
      });
    });

    shellThemeButtons.forEach(function (btn) {
      btn.addEventListener("click", function () {
        applyShellTheme(btn.getAttribute("data-shell-theme-btn"));
      });
    });

    // Receive screen metadata (states, theme lock & active sub-action) from iframe
    window.addEventListener("message", function (event) {
      const data = event && event.data;
      if (!data || typeof data !== "object") return;

      if (data.type === "mockup:screen-ready") {
        if (data.screen) {
          current.screen = data.screen;
          const matched = findScreenButton(data.screen);
          if (matched) {
            selectButton(matched, false);
          }
        }
        applyAppThemeLock(data.lockedTheme || null);
        if (data.activeState) {
          current.stateByScreen[current.screen] = data.activeState;
        }
        renderSubstates(data.states || [], data.activeState);
      } else if (data.type === "mockup:state-changed" && data.state) {
        current.stateByScreen[current.screen] = data.state;
        highlightSubstate(data.state);
      }
    });

    applyShellTheme(current.shellTheme);
    applyAppTheme(current.appTheme);
    applyViewport(current.viewport);
    selectButton(current.activeBtn, true);
  }

  /* ------------------------------------------------------------------------
     B. SCREEN MODE (screens/*.html)
     ------------------------------------------------------------------------ */
  function initScreen() {
    const views = Array.from(document.querySelectorAll("[data-state-view]"));
    const states = views.map(function (el) {
      const key = el.getAttribute("data-state-view");
      const label =
        el.getAttribute("data-state-label") ||
        key.charAt(0).toUpperCase() + key.slice(1);
      return {
        key: key,
        label: label,
        overlay: el.getAttribute("data-state-overlay") === "true",
      };
    });

    const validKeys = new Set(
      states.map(function (s) {
        return s.key;
      })
    );
    const defaultKey = states.length > 0 ? states[0].key : "default";

    let activeTheme = "light";
    let activeState = defaultKey;

    function postToParent(payload) {
      if (window.parent && window.parent !== window) {
        try {
          window.parent.postMessage(payload, "*");
        } catch (_) {
          /* ignore */
        }
      }
    }

    const lockedTheme = document.documentElement.getAttribute("data-theme-locked");

    function applyTheme(theme) {
      const resolved = lockedTheme || theme;
      if (!resolved) return;
      activeTheme = resolved;
      document.documentElement.setAttribute("data-theme", resolved);
    }

    function applyState(stateKey, notifyParent) {
      const resolved = validKeys.has(stateKey) ? stateKey : defaultKey;
      activeState = resolved;
      document.documentElement.setAttribute("data-state", resolved);

      const meta = states.find(function (s) {
        return s.key === resolved;
      });
      const isOverlay = Boolean(meta && meta.overlay);

      views.forEach(function (el) {
        const key = el.getAttribute("data-state-view");
        const shouldShow =
          key === resolved || (isOverlay && key === defaultKey);
        el.classList.toggle("is-state-active", shouldShow);
      });

      if (notifyParent) {
        postToParent({ type: "mockup:state-changed", state: resolved });
      }
    }

    const fromHash = parseHashParams(window.location.hash);
    applyTheme(fromHash.theme || document.documentElement.getAttribute("data-theme") || "light");
    applyState(fromHash.state || defaultKey, false);

    // Announce screen, theme lock & contextual sub-states to the parent shell
    const fileName = window.location.pathname.split("/").pop();
    postToParent({
      type: "mockup:screen-ready",
      screen: fileName ? "screens/" + fileName : "",
      lockedTheme: lockedTheme || null,
      states: states.map(function (s) {
        return { key: s.key, label: s.label };
      }),
      activeState: activeState,
    });

    window.addEventListener("message", function (event) {
      const data = event && event.data;
      if (!data || data.type !== "mockup:sync") return;
      if (data.theme) applyTheme(data.theme);
      if (data.state) applyState(data.state, false);
    });

    window.addEventListener("hashchange", function () {
      const updated = parseHashParams(window.location.hash);
      if (updated.theme) applyTheme(updated.theme);
      if (updated.state) applyState(updated.state, true);
    });

    // Handle internal sub-action triggers (data-set-state) & screen navigation links
    document.addEventListener("click", function (event) {
      const stateTrigger = event.target.closest("[data-set-state]");
      if (stateTrigger) {
        event.preventDefault();
        applyState(stateTrigger.getAttribute("data-set-state"), true);
        return;
      }

      const link = event.target.closest("a[href]");
      if (!link) return;
      const href = link.getAttribute("href");
      if (!href || href.startsWith("#") || /^https?:\/\//i.test(href)) return;
      if (href.endsWith(".html") || href.indexOf(".html#") !== -1) {
        event.preventDefault();
        const base = href.split("#")[0];
        window.location.href = base + buildHash(activeTheme, "");
      }
    });
  }

  document.addEventListener("DOMContentLoaded", function () {
    if (document.body.classList.contains("mockup-shell")) {
      initShell();
    } else if (document.body.classList.contains("mockup-screen")) {
      initScreen();
    }
  });
})();
