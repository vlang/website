"use strict";
document.documentElement.classList.replace("no-js", "js");

const reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)");
const statusMessage = document.querySelector("#site-status");
const messages = document.body?.dataset || {};
function announce(message) {
  if (statusMessage) statusMessage.textContent = message;
}

// Keep the self-hosting example useful on the visitor's machine. The Linux
// command in the markup remains a functional no-JavaScript fallback.
const vDownloadCommand = document.querySelector("[data-v-download-command]");
const vReleaseUrl = "https://github.com/vlang/v/releases/latest/download/";

function vDownloadDetails(platform, architecture = "") {
  const normalizedPlatform = platform.toLowerCase();
  const normalizedArchitecture = architecture.toLowerCase();

  if (normalizedPlatform.includes("win")) {
    return {
      archive: "v_windows.zip",
      command:
        "curl.exe -LO " +
        vReleaseUrl +
        "v_windows.zip\n" +
        "Expand-Archive v_windows.zip -DestinationPath v\n" +
        "cd v\n" +
        "Measure-Command { .\\v.exe self }",
    };
  }

  if (normalizedPlatform.includes("mac")) {
    const archive = normalizedArchitecture.includes("x86")
      ? "v_macos_x86_64.zip"
      : "v_macos_arm64.zip";
    return {
      archive,
      command:
        "curl -LO " +
        vReleaseUrl +
        archive +
        "\nunzip " +
        archive.replace(".zip", "") +
        " && cd v\n" +
        "time ./v self",
    };
  }

  return {
    archive: "v_linux.zip",
    command:
      "wget " +
      vReleaseUrl +
      "v_linux.zip\n" +
      "unzip v_linux && cd v\n" +
      "time ./v self",
  };
}

function updateVDownloadCommand(platform, architecture) {
  if (!vDownloadCommand) return;
  const download = vDownloadDetails(platform, architecture);
  vDownloadCommand.textContent = download.command;
  vDownloadCommand.dataset.vDownloadArchive = download.archive;
}

if (vDownloadCommand) {
  const userAgentData = navigator.userAgentData;
  const fallbackPlatform = navigator.userAgent || navigator.platform || "Linux";
  updateVDownloadCommand(userAgentData?.platform || fallbackPlatform);

  // Chromium client hints distinguish Intel and Apple Silicon Macs. Safari
  // intentionally masks that distinction, so it receives the Apple Silicon
  // build that is already the site's default download.
  userAgentData
    ?.getHighEntropyValues(["architecture", "platform"])
    .then(({ architecture, platform }) =>
      updateVDownloadCommand(platform || fallbackPlatform, architecture),
    )
    .catch(() => {});
}

// Navigation remains ordinary links; the menu is only needed on small screens.
const menuToggle = document.querySelector(".menu-toggle");
const mainNav = document.querySelector("#main-nav");
function closeMenu() {
  menuToggle?.setAttribute("aria-expanded", "false");
  mainNav?.classList.remove("is-open");
}
menuToggle?.addEventListener("click", () => {
  const open = menuToggle.getAttribute("aria-expanded") !== "true";
  menuToggle.setAttribute("aria-expanded", String(open));
  mainNav.classList.toggle("is-open", open);
});
mainNav?.addEventListener("click", (event) => {
  if (event.target.closest("a")) closeMenu();
});
document.addEventListener("keydown", (event) => {
  if (event.key === "Escape") {
    if (menuToggle?.getAttribute("aria-expanded") === "true") {
      closeMenu();
      menuToggle.focus();
    }
    document
      .querySelectorAll(".download-menu[open], .hero-download-menu[open]")
      .forEach((menu) => menu.removeAttribute("open"));
  }
});
document.addEventListener("click", (event) => {
  if (!event.target.closest(".site-header")) closeMenu();
  document
    .querySelectorAll(".download-menu[open], .hero-download-menu[open]")
    .forEach((menu) => {
      if (!menu.contains(event.target)) menu.removeAttribute("open");
    });
});

const language = document.querySelector("#select_lang");
language?.addEventListener("change", async () => {
  const previous = document.documentElement.lang;
  language.disabled = true;
  try {
    const response = await fetch(
      "/change_lang/" + encodeURIComponent(language.value),
      { method: "POST" },
    );
    if (!response.ok) throw new Error("Language change failed");
    window.location.reload();
  } catch {
    language.value = previous;
    language.disabled = false;
		announce(messages.i18nLanguageError);
  }
});

// Pause for keyboard interaction, pointer hover, background tabs, or offscreen
// content. A user pause persists across slide changes.
const showcase = document.querySelector(".showcase");
if (showcase) {
  const slides = [...showcase.querySelectorAll(".demo-slide")];
  const tabs = [...showcase.querySelectorAll('[role="tab"]')];
  const toggle = showcase.querySelector("#demo-toggle");
  let current = 0;
  let elapsed = 0;
  let previousTime = 0;
  // The primary showcase video is intentionally configured to autoplay.
  let userPaused = false;
  let hovering = false;
  let focused = false;
  let inView = true;
  let fullVideo = false;
  let frame = 0;
  const paused = () =>
    userPaused ||
    hovering ||
    focused ||
    !inView ||
    document.hidden ||
    fullVideo;

  let onSyncMedia = () => {};
  function syncMedia() {
    onSyncMedia();
    slides.forEach((slide, index) => {
      const video = slide.querySelector("video");
      if (!video) return;
      if (video.dataset.recording) {
        if (index !== current || !inView || document.hidden) video.pause();
        return;
      }
      if (index !== current) {
        video.pause();
        return;
      }
      if (video.dataset.src) {
        video.src = video.dataset.src;
        delete video.dataset.src;
      }
      if (userPaused || !inView || document.hidden || fullVideo) {
        video.pause();
        return;
      }
      // Set the media state in addition to the markup attributes. This keeps
      // muted autoplay reliable in browsers that inspect the property when
      // deciding whether an automatic play request is allowed.
      video.muted = true;
      video.defaultMuted = true;
      video.volume = 0;
      video.play().catch(() => {
        /* Native controls remain available if autoplay is blocked. */
      });
    });
    if (paused()) {
      cancelAnimationFrame(frame);
      frame = 0;
      previousTime = 0;
    } else if (!frame) frame = requestAnimationFrame(tick);
  }
  function syncButton() {
    if (toggle) {
      toggle.setAttribute("aria-pressed", String(userPaused));
      toggle.setAttribute(
        "aria-label",
		userPaused ? messages.i18nResumeDemos : messages.i18nPauseDemos,
      );
      toggle.innerHTML =
        '<span aria-hidden="true">' + (userPaused ? "▶" : "Ⅱ") + "</span>";
    }
    syncMedia();
  }
  function selectSlide(index, focusTab = false) {
    current = (index + slides.length) % slides.length;
    elapsed = 0;
    previousTime = 0;
    fullVideo = false;
    slides.forEach((slide, i) => {
      slide.hidden = i !== current;
      slide.classList.toggle("is-active", i === current);
      const iframe = slide.querySelector("iframe");
      if (iframe && i !== current) {
        iframe.remove();
        slide
          .querySelectorAll(".doom-media > img, .doom-media > button")
          .forEach((el) => {
            el.hidden = false;
          });
      }
      const video = slide.querySelector("video");
      if (video && i !== current) video.pause();
      tabs[i].setAttribute("aria-selected", String(i === current));
      tabs[i].tabIndex = i === current ? 0 : -1;
      tabs[i].querySelector(".tab-progress").style.transform = "scaleX(0)";
    });
    if (focusTab) tabs[current].focus({ preventScroll: true });
    // Scroll only the tab strip, never the visitor's document.
    const strip = showcase.querySelector(".demo-tabs");
    const tab = tabs[current];
    if (
      tab.offsetLeft < strip.scrollLeft ||
      tab.offsetLeft + tab.offsetWidth > strip.scrollLeft + strip.clientWidth
    ) {
      strip.scrollTo({
        left: tab.offsetLeft - strip.offsetLeft,
        behavior: reducedMotion.matches ? "instant" : "smooth",
      });
    }
    syncMedia();
  }
  function tick(timestamp) {
    frame = 0;
    if (paused()) {
      previousTime = 0;
      return;
    }
    if (previousTime) elapsed += Math.min(timestamp - previousTime, 100);
    previousTime = timestamp;
    const duration = Number(slides[current].dataset.duration) || 12000;
    tabs[current].querySelector(".tab-progress").style.transform =
      "scaleX(" + Math.min(elapsed / duration, 1) + ")";
    if (elapsed >= duration) selectSlide(current + 1);
    if (!frame) frame = requestAnimationFrame(tick);
  }
  tabs.forEach((tab, i) => {
    tab.addEventListener("click", () => selectSlide(i));
    tab.addEventListener("keydown", (event) => {
      const destinations = {
        ArrowRight: current + 1,
        ArrowLeft: current - 1,
        Home: 0,
        End: slides.length - 1,
      };
      if (event.key in destinations) {
        event.preventDefault();
        selectSlide(destinations[event.key], true);
      }
    });
  });
  showcase
    .querySelector("#demo-prev")
    ?.addEventListener("click", () => selectSlide(current - 1));
  showcase
    .querySelector("#demo-next")
    ?.addEventListener("click", () => selectSlide(current + 1));
  toggle?.addEventListener("click", () => {
    userPaused = !userPaused;
    syncButton();
  });
  showcase.addEventListener("mouseenter", () => {
    hovering = true;
    syncMedia();
  });
  showcase.addEventListener("mouseleave", () => {
    hovering = false;
    syncMedia();
  });
  showcase.addEventListener("focusin", () => {
    focused = true;
    syncMedia();
  });
  showcase.addEventListener("focusout", () => {
    queueMicrotask(() => {
      focused = showcase.contains(document.activeElement);
      syncMedia();
    });
  });
  document.addEventListener("visibilitychange", syncMedia);
  new IntersectionObserver(
    (entries) => {
      inView = entries[0].isIntersecting;
      syncMedia();
    },
    { threshold: 0.15 },
  ).observe(showcase);
  showcase.querySelectorAll("[data-youtube]").forEach((button) =>
    button.addEventListener("click", () => {
      const iframe = document.createElement("iframe");
		iframe.title = messages.i18nDoomVideoTitle;
      iframe.src =
        "https://www.youtube-nocookie.com/embed/" +
        button.dataset.youtube +
        "?autoplay=1&rel=0";
      iframe.allow =
        "autoplay; encrypted-media; picture-in-picture; fullscreen";
      iframe.referrerPolicy = "strict-origin-when-cross-origin";
      iframe.allowFullscreen = true;
      button.parentElement.querySelector("img").hidden = true;
      button.hidden = true;
      button.parentElement.append(iframe);
      fullVideo = true;
      userPaused = true;
      syncButton();
      iframe.focus();
    }),
  );
  showcase
    .querySelector("[data-local-video]")
    ?.addEventListener("click", (event) => {
      event.preventDefault();
      const source = event.currentTarget.dataset.localVideo;
      let video = document.querySelector(".recording-player");
      if (!video) {
        video = document.createElement("video");
        video.className = "recording-player";
        video.dataset.recording = "true";
        video.src = source;
        video.controls = true;
        video.playsInline = true;
        video.setAttribute(
          "aria-label",
		messages.i18nRecordingLabel,
        );
        const track = document.createElement("track");
        track.kind = "captions";
        track.src = "/media/compilation.vtt";
        track.srclang = "en";
		track.label = messages.i18nEnglish;
        video.append(track);
        document.querySelector(".terminal-window").append(video);
      }
      fullVideo = true;
      userPaused = true;
      syncButton();
      video.play().catch(() => {});
      video.focus();
    });
  const wasmPanel = showcase.querySelector("#wasm-wave-panel");
  if (wasmPanel) {
    const wasmSlide = wasmPanel.closest(".demo-slide");
    const canvas = wasmPanel.querySelector("#wasm-wave-canvas");
    const ctx = canvas?.getContext("2d", { alpha: false });
    const simCanvas = document.createElement("canvas");
    const simCtx = simCanvas.getContext("2d");
    const bloomCanvas = document.createElement("canvas");
    const bloomCtx = bloomCanvas.getContext("2d");
    const telemetry = wasmPanel.querySelector("[data-wasm-telemetry]");
    const toggleBtn = wasmPanel.querySelector('[data-wasm-action="toggle"]');
    const playLabel = wasmPanel.dataset.i18nPlay || "Play";
    const pauseLabel = wasmPanel.dataset.i18nPause || "Pause";
    let sim = null;
    let loading = false;
    let simHandle = 0;
    let simW = 192;
    let simH = 120;
    let simPreset = 0;
    let simViz = 0;
    let simPaused = reducedMotion.matches;
    let simRaf = 0;
    let imageData = null;
    let byteCount = 0;
    let fpsCounter = 0;
    let fpsWindowStart = performance.now();
    let lastStepMs = 0;
    let vignetteGrad = null;
    let vigW = 0;
    let vigH = 0;
    let lastNx = 0.5;
    let lastNy = 0.5;

    function syncCanvasSize() {
      if (!canvas) return;
      const rect = canvas.getBoundingClientRect();
      const dpr = Math.min(window.devicePixelRatio || 1, 2);
      const targetW = Math.max(320, Math.round((rect.width || 640) * dpr));
      const targetH = Math.max(200, Math.round((rect.height || 400) * dpr));
      if (canvas.width !== targetW || canvas.height !== targetH) {
        canvas.width = targetW;
        canvas.height = targetH;
        vignetteGrad = null;
      }
    }

    if (canvas && "ResizeObserver" in window) {
      new ResizeObserver(() => {
        syncCanvasSize();
        if (sim && imageData) compositeFrame();
      }).observe(wasmPanel);
    }

    function syncSimToggle() {
      if (!toggleBtn) return;
      toggleBtn.setAttribute("aria-pressed", String(simPaused));
      toggleBtn.textContent = simPaused ? playLabel : pauseLabel;
    }

    function compositeFrame() {
      if (!ctx || !canvas) return;
      const dw = canvas.width;
      const dh = canvas.height;
      if (dw <= 0 || dh <= 0) return;

      ctx.globalCompositeOperation = "source-over";
      ctx.globalAlpha = 1;
      ctx.filter = "none";
      ctx.imageSmoothingEnabled = true;
      ctx.imageSmoothingQuality = "high";
      ctx.drawImage(simCanvas, 0, 0, dw, dh);

      if (bloomCtx && bloomCanvas.width > 0 && bloomCanvas.height > 0) {
        bloomCtx.globalCompositeOperation = "source-over";
        bloomCtx.imageSmoothingEnabled = true;
        bloomCtx.imageSmoothingQuality = "medium";
        bloomCtx.clearRect(0, 0, bloomCanvas.width, bloomCanvas.height);
        bloomCtx.drawImage(simCanvas, 0, 0, bloomCanvas.width, bloomCanvas.height);

        ctx.save();
        ctx.globalCompositeOperation = "screen";
        ctx.globalAlpha = 0.28;
        ctx.filter = "blur(8px)";
        ctx.drawImage(bloomCanvas, 0, 0, dw, dh);
        ctx.restore();
      }

      if (!vignetteGrad || vigW !== dw || vigH !== dh) {
        vigW = dw;
        vigH = dh;
        const cx = dw * 0.5;
        const cy = dh * 0.5;
        const rOut = Math.hypot(cx, cy);
        vignetteGrad = ctx.createRadialGradient(cx, cy, rOut * 0.65, cx, cy, rOut);
        vignetteGrad.addColorStop(0, "rgba(2, 5, 14, 0)");
        vignetteGrad.addColorStop(1, "rgba(2, 5, 14, 0.34)");
      }
      ctx.globalCompositeOperation = "source-over";
      ctx.fillStyle = vignetteGrad;
      ctx.fillRect(0, 0, dw, dh);
    }

    function drawSimFrame() {
      if (!sim || !simCtx || !ctx) return;
      const fbPtr = sim.sim_fb_ptr(simHandle);
      const view = new Uint8ClampedArray(sim.memory.buffer, fbPtr, simW * simH * 4);
      if (!imageData || imageData.width !== simW || imageData.height !== simH) {
        imageData = simCtx.createImageData(simW, simH);
      }
      imageData.data.set(view);
      simCtx.putImageData(imageData, 0, 0);
      compositeFrame();
    }

    function updateTelemetry(now) {
      if (!telemetry || !sim) return;
      fpsCounter++;
      if (now - fpsWindowStart >= 500) {
        const fps = Math.round((fpsCounter * 1000) / (now - fpsWindowStart));
        const kb = (byteCount / 1024).toFixed(1);
        const ticks = sim.sim_step_count(simHandle);
        telemetry.textContent =
          `${kb} KB · 0 imports · ${lastStepMs.toFixed(2)} ms/step · ${fps} fps · #${ticks}`;
        fpsCounter = 0;
        fpsWindowStart = now;
      }
    }

    function simActive() {
      return (
        Boolean(sim) &&
        Boolean(wasmSlide) &&
        !wasmSlide.hidden &&
        !simPaused &&
        inView &&
        !document.hidden
      );
    }

    function runSimLoop(now) {
      simRaf = 0;
      if (!simActive()) return;
      const t0 = performance.now();
      sim.sim_step(simHandle, 1);
      lastStepMs = performance.now() - t0;
      drawSimFrame();
      updateTelemetry(now);
      simRaf = requestAnimationFrame(runSimLoop);
    }

    function syncSimLoop() {
      if (simActive()) {
        if (!simRaf) {
          fpsCounter = 0;
          fpsWindowStart = performance.now();
          simRaf = requestAnimationFrame(runSimLoop);
        }
      } else if (simRaf) {
        cancelAnimationFrame(simRaf);
        simRaf = 0;
      }
    }

    async function ensureWasmReady() {
      if (sim || loading || !canvas || !ctx || !simCtx) return;
      loading = true;
      try {
        const res = await fetch(wasmPanel.dataset.wasmUrl || "/wasm/v_wave_sim.wasm");
        if (!res.ok) throw new Error(`HTTP ${res.status}`);
        const bytes = await res.arrayBuffer();
        byteCount = bytes.byteLength;
        const { instance } = await WebAssembly.instantiate(bytes, {});
        sim = instance.exports;
        simW = sim.sim_width();
        simH = sim.sim_height();
        simCanvas.width = simW;
        simCanvas.height = simH;
        bloomCanvas.width = Math.max(64, simW >> 1);
        bloomCanvas.height = Math.max(40, simH >> 1);
        syncCanvasSize();
        simHandle = sim.sim_init(simPreset);
        drawSimFrame();
        if (telemetry) {
          telemetry.textContent = `${(byteCount / 1024).toFixed(1)} KB · 0 imports · 0 B alloc/frame`;
        }
        syncSimLoop();
      } catch (err) {
        if (telemetry) telemetry.textContent = `WASM unavailable (${err.message})`;
      } finally {
        loading = false;
      }
    }

    function injectRipple(event, isInitial) {
      if (!sim || !canvas) return;
      const rect = canvas.getBoundingClientRect();
      if (!rect.width || !rect.height) return;
      const nx = Math.min(1, Math.max(0, (event.clientX - rect.left) / rect.width));
      const ny = Math.min(1, Math.max(0, (event.clientY - rect.top) / rect.height));
      if (isInitial) {
        sim.sim_ripple(simHandle, nx, ny, 2.8, 0.072);
      } else {
        const dist = Math.hypot(nx - lastNx, ny - lastNy);
        const steps = Math.max(1, Math.min(14, Math.ceil(dist / 0.018)));
        for (let i = 1; i <= steps; i++) {
          const t = i / steps;
          sim.sim_ripple(
            simHandle,
            lastNx + (nx - lastNx) * t,
            lastNy + (ny - lastNy) * t,
            1.7,
            0.055,
          );
        }
      }
      lastNx = nx;
      lastNy = ny;
      if (simPaused) {
        sim.sim_step(simHandle, 1);
        drawSimFrame();
      }
    }

    let dragging = false;
    canvas?.addEventListener("pointerdown", (event) => {
      dragging = true;
      wasmPanel.classList.add("is-dragging");
      canvas.setPointerCapture?.(event.pointerId);
      injectRipple(event, true);
    });
    canvas?.addEventListener("pointermove", (event) => {
      if (dragging) injectRipple(event, false);
    });
    const endRipple = () => {
      dragging = false;
      wasmPanel.classList.remove("is-dragging");
    };
    canvas?.addEventListener("pointerup", endRipple);
    canvas?.addEventListener("pointercancel", endRipple);

    wasmPanel.querySelectorAll("[data-wasm-action]").forEach((btn) => {
      btn.addEventListener("click", () => {
        if (!sim) {
          ensureWasmReady();
          return;
        }
        const action = btn.dataset.wasmAction;
        if (action === "preset") {
          simPreset = (simPreset + 1) % 3;
          sim.sim_reset(simHandle, simPreset);
          drawSimFrame();
        } else if (action === "palette") {
          simViz = (simViz + 1) % 3;
          sim.sim_set_viz_mode(simHandle, simViz);
          drawSimFrame();
        } else if (action === "toggle") {
          simPaused = !simPaused;
          syncSimToggle();
          syncSimLoop();
        } else if (action === "step") {
          sim.sim_step(simHandle, 1);
          drawSimFrame();
          if (telemetry) {
            const kb = (byteCount / 1024).toFixed(1);
            telemetry.textContent = `${kb} KB · 0 imports · #${sim.sim_step_count(simHandle)}`;
          }
        } else if (action === "reset") {
          sim.sim_reset(simHandle, simPreset);
          drawSimFrame();
        }
      });
    });

    syncSimToggle();
    onSyncMedia = () => {
      if (wasmSlide && !wasmSlide.hidden) {
        ensureWasmReady();
      }
      syncSimLoop();
    };
  }
  syncButton();
}

async function copyText(text, button) {
  const original = button.textContent;
  try {
    await navigator.clipboard.writeText(text);
		button.textContent = messages.i18nCopied;
		announce(messages.i18nCopiedStatus);
  } catch {
    // Select the source so copying still works without clipboard permission.
    const source =
      document.getElementById(button.dataset.copy) ||
      document.querySelector(".example-code:not([hidden])");
    if (source) {
      const range = document.createRange();
      range.selectNodeContents(source);
      const selection = window.getSelection();
      selection.removeAllRanges();
      selection.addRange(range);
    }
		button.textContent = messages.i18nSelectCopy;
    announce(
		messages.i18nClipboardError,
    );
  }
  window.setTimeout(() => {
    button.textContent = original;
  }, 2200);
}
document.querySelectorAll("[data-copy]").forEach((button) =>
  button.addEventListener("click", () => {
    const source = document.getElementById(button.dataset.copy);
    if (source) copyText(source.textContent.trim(), button);
  }),
);
const exampleSelect = document.querySelector("#example-select");
exampleSelect?.addEventListener("change", () => {
  document.querySelectorAll(".example-code").forEach((example) => {
    example.hidden = example.id !== exampleSelect.value;
  });
});
document
  .querySelector("[data-copy-example]")
  ?.addEventListener("click", (event) => {
    const example = document.querySelector(".example-code:not([hidden])");
    if (example) copyText(example.textContent.trim(), event.currentTarget);
  });
document.querySelectorAll("[data-scroll]").forEach((button) =>
  button.addEventListener("click", () => {
    const track = document.getElementById(button.dataset.scroll);
    track?.scrollBy({
      left: Number(button.dataset.direction) * (track.clientWidth * 0.85),
      behavior: reducedMotion.matches ? "instant" : "smooth",
    });
  }),
);
function revealFeature() {
  const hash = window.location.hash.slice(1);
  if (!hash) return;
  const target = document.getElementById(hash);
  if (target?.matches(".feature-detail")) target.open = true;
}
window.addEventListener("hashchange", revealFeature);
revealFeature();
// All example text is escaped before highlighting; no remote syntax library.
function highlight(code) {
  const tokens =
    /(\/\/[^\n]*|'(?:[^'\\]|\\.)*'|"(?:[^"\\]|\\.)*"|\b(?:fn|mut|pub|struct|return|if|else|for|in|or|import|sql|select|from|where|limit|insert|into|true|false)\b)/g;
  const fragment = document.createDocumentFragment();
  let last = 0;
  for (const match of code.matchAll(tokens)) {
    fragment.append(document.createTextNode(code.slice(last, match.index)));
    const span = document.createElement("span");
    span.className = match[0].startsWith("//")
      ? "comment"
      : /^["']/.test(match[0])
        ? "string"
        : "keyword";
    span.textContent = match[0];
    fragment.append(span);
    last = match.index + match[0].length;
  }
  fragment.append(document.createTextNode(code.slice(last)));
  return fragment;
}
document
  .querySelectorAll(".example-code")
  .forEach((code) => code.replaceChildren(highlight(code.textContent)));
// Autoplay is confined to the showcase. Detailed legacy videos stay user-controlled.
