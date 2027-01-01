// Official Tencent Cloud TCPlayer bridge (minimal, zero DRM bypass).
// Mounts official TCPlayer SDK with legitimate appID, fileID, psign/yinpin,
// v_cube licenseUrl, and waterMarkDto overlays.
(function (global) {
  "use strict";

  const SDK_URL =
    "https://osscdn2.zhongheschool.com/common/defaultType/202410/202410302021260428.js";
  const DEFAULT_LICENSE =
    "https://license.vod2.myqcloud.com/license/v2/1256142582_1/v_cube.license";
  const instances = Object.create(null);
  let sdkPromise = null;

  function loadSdk() {
    if (typeof global.TCPlayer === "function") return Promise.resolve(global.TCPlayer);
    if (sdkPromise) return sdkPromise;
    sdkPromise = new Promise(function (resolve, reject) {
      if (typeof navigator !== "undefined" && navigator.onLine === false) {
        sdkPromise = null;
        reject(new Error("当前处于离线状态，无法加载腾讯云播放器 SDK"));
        return;
      }
      const script = document.createElement("script");
      script.src = SDK_URL;
      script.async = true;
      script.onload = function () {
        if (typeof global.TCPlayer === "function") {
          resolve(global.TCPlayer);
        } else {
          sdkPromise = null;
          if (script.parentNode) script.parentNode.removeChild(script);
          reject(new Error("腾讯云 TCPlayer SDK 未正确暴露 window.TCPlayer"));
        }
      };
      script.onerror = function () {
        sdkPromise = null;
        if (script.parentNode) script.parentNode.removeChild(script);
        reject(new Error("腾讯云 TCPlayer SDK 加载失败，请检查网络连接"));
      };
      document.head.appendChild(script);
    });
    return sdkPromise;
  }

  function dispose(containerId) {
    const entry = instances[containerId];
    if (!entry) return;
    try {
      if (entry.player && typeof entry.player.dispose === "function") entry.player.dispose();
    } catch (_) {}
    delete instances[containerId];
    const host = document.getElementById(containerId);
    if (host) host.replaceChildren();
  }

  function mount(containerId, configJson, onProgress, onStatus) {
    let cfg;
    try {
      cfg = typeof configJson === "string" ? JSON.parse(configJson) : configJson || {};
    } catch (e) {
      if (onStatus) onStatus("error", "播放参数解析失败: " + e.message);
      return;
    }
    dispose(containerId);
    const host = document.getElementById(containerId);
    if (!host) return;
    if (!cfg.fileID || !cfg.appID) {
      if (onStatus) onStatus("unavailable", "暂无有效腾讯云点播参数（fileID / appID）");
      return;
    }

    const entry = { cfg: cfg, player: null, onProgress: onProgress, onStatus: onStatus, lastTick: 0 };
    instances[containerId] = entry;
    if (onStatus) onStatus("loading", "正在加载官方腾讯云播放器...");

    loadSdk()
      .then(function (TCPlayer) {
        if (instances[containerId] !== entry) return;
        const vidId = containerId + "-video";
        const videoEl = document.createElement("video");
        videoEl.id = vidId;
        videoEl.setAttribute("preload", "auto");
        videoEl.setAttribute("playsinline", "");
        videoEl.setAttribute("webkit-playsinline", "");
        videoEl.style.width = "100%";
        videoEl.style.height = "100%";
        host.replaceChildren(videoEl);
        const activePsign = cfg.audioOnly && cfg.audioPsign ? cfg.audioPsign : cfg.psign;
        const opts = {
          fileID: String(cfg.fileID),
          appID: String(cfg.appID),
          licenseUrl: cfg.licenseUrl || DEFAULT_LICENSE,
          playbackRates: [0.75, 1, 1.25, 1.5, 2],
          autoplay: false,
        };
        if (activePsign) opts.psign = activePsign;
        if (cfg.t) opts.t = cfg.t;
        if (cfg.us) opts.us = cfg.us;
        if (!activePsign && cfg.sign) opts.sign = cfg.sign;
        if (cfg.waterThirdMark && cfg.waterMarkText) {
          opts.plugins = {
            DynamicWatermark: {
              type: "text",
              color: cfg.waterMarkColor || "rgba(255,255,255,0.35)",
              content: cfg.waterMarkText,
              speed: 0.15,
              opacity: typeof cfg.waterMarkOpacity === "number" ? cfg.waterMarkOpacity : 0.85,
              fontSize: (cfg.waterMarkFontSize || 14) + "px",
            },
          };
        }
        const player = TCPlayer(vidId, opts);
        entry.player = player;
        if (onStatus) onStatus("ready", "");

        player.on("loadedmetadata", function () {
          if (cfg.lastPlayPosition > 0) {
            try { player.currentTime(cfg.lastPlayPosition); } catch (_) {}
          }
          if (cfg.playbackRate && cfg.playbackRate !== 1) {
            try { player.playbackRate(cfg.playbackRate); } catch (_) {}
          }
        });
        player.on("timeupdate", function () {
          const now = Date.now();
          if (now - entry.lastTick < 800) return;
          entry.lastTick = now;
          try {
            if (onProgress) onProgress(player.currentTime() || 0, player.duration() || 0, !!player.paused());
          } catch (_) {}
        });
        player.on("play", function () { if (onStatus) onStatus("playing", ""); });
        player.on("pause", function () { if (onStatus) onStatus("paused", ""); });
        player.on("ended", function () { if (onStatus) onStatus("ended", ""); });
        player.on("error", function (err) {
          if (onStatus) onStatus("error", (err && err.data && err.data.message) || "播放器加载失败");
        });
      })
      .catch(function (err) {
        if (instances[containerId] === entry && onStatus) {
          onStatus("offline", (err && err.message) || "无法加载官方 TCPlayer SDK");
        }
      });
  }

  function withPlayer(containerId, fn) {
    const entry = instances[containerId];
    if (!entry || !entry.player) return undefined;
    try { return fn(entry.player, entry); } catch (_) { return undefined; }
  }

  const api = {
    mount: mount,
    dispose: dispose,
    seekBy: function (containerId, deltaSecs) {
      return withPlayer(containerId, function (p) {
        const dur = p.duration() || 0;
        const cur = p.currentTime() || 0;
        const next = Math.max(0, dur > 0 ? Math.min(dur, cur + deltaSecs) : cur + deltaSecs);
        p.currentTime(next);
        return next;
      });
    },
    seekTo: function (containerId, absSecs) {
      return withPlayer(containerId, function (p) {
        const next = Math.max(0, Number(absSecs) || 0);
        p.currentTime(next);
        return next;
      });
    },
    setRate: function (containerId, rate) {
      const entry = instances[containerId];
      if (entry && entry.cfg) entry.cfg.playbackRate = rate;
      withPlayer(containerId, function (p) { p.playbackRate(rate); });
    },
    setAudioOnly: function (containerId, audioOnly) {
      const entry = instances[containerId];
      if (!entry || !entry.cfg) return;
      if (!!entry.cfg.audioOnly === !!audioOnly) return;
      let resumePos = entry.cfg.lastPlayPosition || 0;
      if (entry.player) {
        try { resumePos = entry.player.currentTime() || resumePos; } catch (_) {}
      }
      const nextCfg = Object.assign({}, entry.cfg, { audioOnly: !!audioOnly, lastPlayPosition: resumePos });
      mount(containerId, nextCfg, entry.onProgress, entry.onStatus);
    },
    togglePlay: function (containerId) {
      return !!withPlayer(containerId, function (p) {
        if (p.paused()) { p.play(); return true; }
        p.pause();
        return false;
      });
    },
    requestFullscreen: function (containerId) {
      const host = document.getElementById(containerId);
      const target = (host && host.parentElement) || host;
      if (!target) return;
      const req = target.requestFullscreen || target.webkitRequestFullscreen;
      if (typeof req === "function") {
        Promise.resolve(req.call(target)).catch(function () {});
      }
      if (global.screen && global.screen.orientation && typeof global.screen.orientation.lock === "function") {
        global.screen.orientation.lock("landscape").catch(function () {});
      }
    },
  };

  global.QingMeiTcPlayer = api;
  global.QingMeiTcPlayerBridge = api;
})(window);
