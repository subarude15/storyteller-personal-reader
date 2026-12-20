import "./foliate-js/view.js";
import { Overlayer } from "./foliate-js/overlayer.js";
import { SpanHighlighter } from "./SpanHighlighter.js";
import { debugLog } from "./DebugConfig.js";
import BookmarkManager from "./BookmarkManager.js";
import PageTurnAnimator from "./PageTurnAnimator.js";
import {
  ReaderHoldArbiter,
  ReaderTapRouter,
  anchorFromCFI,
  resolveSeekRange,
  pendingReaderControls,
} from "./ReaderGestures.js";
import {
  COVER_RECTO_ATTRIBUTE,
  COVER_RECTO_CSS,
  NativeSpreadCurl,
  reportedPages,
  spreadRendererAttributes,
} from "./SpreadLayout.js";

const getCSS = ({
  lineSpacing = 1.4,
  textAlign = "justify",
  hyphenate,
  mediaActiveClass,
  fontSize = 16,
  fontFamily = null,
  marginLeftRight = 8,
  marginTopBottom = 8,
  wordSpacing = 0,
  letterSpacing = 0,
  highlightColor = "#333333",
  highlightThickness = 1.0,
  backgroundColor = null,
  foregroundColor = null,
  customCSS = null,
}) => {
  const activeClass = mediaActiveClass || "epub-media-overlay-active";
  const rawFont = fontFamily === "System Default" ? "serif" : fontFamily;
  const resolvedFontFamily =
    rawFont &&
    rawFont.includes(" ") &&
    !rawFont.includes(",") &&
    !rawFont.includes('"') &&
    !rawFont.includes("'")
      ? `"${rawFont}", serif`
      : rawFont;
  const fontFamilyCSS = resolvedFontFamily
    ? `font-family: ${resolvedFontFamily} !important;`
    : "";
  const marginLR = `${marginLeftRight}%`;
  const marginTB = `${marginTopBottom}%`;

  const backgroundColorCSS = backgroundColor
    ? `background-color: ${backgroundColor} !important;`
    : "background-color: transparent !important;";
  const foregroundColorCSS = foregroundColor
    ? `color: ${foregroundColor} !important;`
    : "";

  return `
    @namespace epub "http://www.idpf.org/2007/ops";
    html {
        color-scheme: light dark;
        ${backgroundColor ? backgroundColorCSS : ""}
    }
    @media (prefers-color-scheme: dark) {
        a:link {
            color: lightblue;
        }
    }
    body {
        padding-left: ${marginLR} !important;
        padding-right: ${marginLR} !important;
        ${backgroundColorCSS}
        ${foregroundColorCSS}
    }
    p, li, blockquote, dd {
        font-size: ${fontSize}px !important;
        ${fontFamilyCSS}
        line-height: ${lineSpacing} !important;
        text-align: ${textAlign};
        -webkit-hyphens: ${hyphenate ? "auto" : "manual"};
        hyphens: ${hyphenate ? "auto" : "manual"};
        -webkit-hyphenate-limit-before: 3;
        -webkit-hyphenate-limit-after: 2;
        -webkit-hyphenate-limit-lines: 2;
        hanging-punctuation: allow-end last;
        widows: 2;
        word-spacing: ${wordSpacing}em !important;
        letter-spacing: ${letterSpacing}em !important;
        ${foregroundColorCSS}
    }
    div {
        font-size: ${fontSize}px !important;
        ${fontFamilyCSS}
        line-height: ${lineSpacing} !important;
        word-spacing: ${wordSpacing}em !important;
        letter-spacing: ${letterSpacing}em !important;
        ${foregroundColorCSS}
    }
    span, font, em, strong, i, b {
        font-size: inherit !important;
        line-height: ${lineSpacing} !important;
        ${fontFamilyCSS}
        word-spacing: ${wordSpacing}em !important;
        letter-spacing: ${letterSpacing}em !important;
        ${foregroundColorCSS}
    }
    h1, h2, h3, h4, h5, h6 {
        ${fontFamilyCSS}
        word-spacing: ${wordSpacing}em !important;
        letter-spacing: ${letterSpacing}em !important;
        ${foregroundColorCSS}
    }
    .silveran-align { text-align: ${textAlign} !important; }
    [align="left"] { text-align: left; }
    [align="right"] { text-align: right; }
    [align="center"] { text-align: center; }
    [align="justify"] { text-align: justify; }
    pre {
        white-space: pre-wrap !important;
    }
    aside[epub|type~="endnote"],
    aside[epub|type~="footnote"],
    aside[epub|type~="note"],
    aside[epub|type~="rearnote"] {
        display: none;
    }
    .${activeClass},
    .${activeClass} * {
        background-color: transparent !important;
        color: inherit !important;
    }
    /* Highlight z-index layering: text floats above SVG overlay */
    p, span, em, strong, i, b, a, div, li, h1, h2, h3, h4, h5, h6, blockquote, dd, dt, pre, code, td, th, caption, label, figcaption {
        position: relative !important;
        z-index: 1 !important;
    }
    ${COVER_RECTO_CSS}
    ${customCSS || ""}
`;
};

/**
 * FoliateManager - Thin wrapper around foliate-view
 *
 * Design principles:
 * - NO business logic or decision-making (Swift's job)
 * - Minimal state (view reference + current styles)
 * - Query foliate state when Swift asks
 * - Execute commands from Swift
 * - Report events to Swift
 */
class FoliateManager {
  #view;
  #fontSize = 20;
  #fontFamily = "System Default";
  #lineSpacing = 1.4;
  #isDarkMode = false;
  #marginLeftRight = 0;
  #marginTopBottom = 8;
  #wordSpacing = 0;
  #letterSpacing = 0;
  #textAlign = "justify";
  #highlightColor = "#333333";
  #highlightThickness = 1.0;
  #backgroundColor = null;
  #foregroundColor = null;
  #customCSS = null;
  #readaloudOverlayers = new Map();
  #readaloudHighlightMode = "background";
  #readaloudSpanHighlighter = new SpanHighlighter();
  #lastSpanHighlightedElement = null;
  #lastSpanHighlightedColor = null;
  #singleColumnMode = true;
  #scrollingMode = false;
  #pageTurnStyle = "slide";
  #pageTurnAnimator = new PageTurnAnimator();
  #spreadMode = false;
  #spreadCurl = new NativeSpreadCurl();
  #swipeCurlId = 0;
  #swipeCommitPending = false;
  #sectionDoc = null;
  #sectionIndex = null;
  #hasAudioNarration = false;
  #enableMarginClickNavigation = true;
  #lastRelocateRange = null;
  #highlightedElement = null;
  #highlightedSectionIndex = null;
  #resizeHandler = null;
  #pendingHighlight = null;
  #tapRouter = null;
  #holdArbiter = new ReaderHoldArbiter({
    onHold: () => this.#handleReaderHold(),
    onHoldRelease: () => this.#handleReaderHoldRelease(),
    isTurnInProgress: () => this.#pageTurnAnimator.isTurnInProgress,
    isScrolled: () => this.#view?.renderer?.scrolled === true,
  });
  #bookmarkManager = (() => {
    console.log("[FoliateManager] Creating BookmarkManager instance");
    return new BookmarkManager();
  })();

  constructor() {
    // Swift may push controls before this object exists; apply them now so
    // the first section never attaches without the selection lock.
    const pending = pendingReaderControls(globalThis.window);
    if (pending) this.setReaderControls(pending);
    globalThis.window?.addEventListener?.("pagehide", () => this.#holdArbiter.dispose());
    this.#attachOuterDocumentFallback();
  }

  #attachOuterDocumentFallback() {
    document.addEventListener("click", (event) => {
      // Ignore taps on the floating selection toolbar
      if (event.target?.closest?.(".silveran-selection-toolbar")) {
        return;
      }
      // Clicks inside section iframes do not bubble here; this only fires for
      // taps in outer margins or when no section document is loaded at all.
      this.clearNonTextSelection();
      this.#reportOverlayToggle();
    });
  }

  #hasMeaningfulSelection(selection) {
    if (!selection || selection.isCollapsed) return false;
    const text = selection.toString().trim();
    return text.length >= 2;
  }

  clearNonTextSelection() {
    try {
      const topSel = window.getSelection?.();
      if (topSel && !topSel.isCollapsed && !this.#hasMeaningfulSelection(topSel)) {
        topSel.removeAllRanges();
      }
    } catch {
      // Ignore selection API errors
    }

    const contents = this.#view?.renderer?.getContents?.() || [];
    for (const content of contents) {
      try {
        const sel = content?.doc?.getSelection?.();
        if (sel && !sel.isCollapsed && !this.#hasMeaningfulSelection(sel)) {
          sel.removeAllRanges();
        }
      } catch {
        // Ignore cross-frame/detached doc errors
      }
    }
  }

  async open(file) {
    debugLog("FoliateManager", "open() called with file:", file.name);

    this.#view = document.createElement("foliate-view");
    this.#view.setAttribute("flow", "paginated");
    this.#view.setAttribute("animated", "");

    const container = document.getElementById("reader-container");
    container.appendChild(this.#view);

    debugLog("FoliateManager", "Setting up event listeners");
    this.#attachEventListeners();

    debugLog("FoliateManager", "Opening file in foliate-view...");
    await this.#view.open(file);

    this.#bookmarkManager.setView(this.#view);
    this.#attachPageTurnAnimator();

    debugLog("FoliateManager", "Book opened, reporting structure to Swift");
    await this.#reportBookStructureReady();

    debugLog("FoliateManager", "Initialization complete");
  }

  #attachPageTurnAnimator() {
    const renderer = this.#view?.renderer;
    if (!renderer) return;
    const host = document.getElementById("reader-container");
    if (this.#pageTurnStyle !== "instant" && !this.#pageTurnAnimator.reduceMotion) {
      renderer.setAttribute("animated", "");
    }
    this.#pageTurnAnimator.attach(renderer, host);
    this.#pageTurnAnimator.applyToRenderer(renderer);
  }

  /**
   * Native WKWebView snapshot reply for page-curl. Stale request ids are
   * rejected inside PageTurnAnimator.
   * @param {number} requestId
   * @param {string|null} dataUrl
   */
  receivePageSnapshot(requestId, dataUrl) {
    this.#pageTurnAnimator.receiveNativeSnapshot(requestId, dataUrl);
  }

  /** Hide selection/highlight toolbar before a page-curl snapshot capture. */
  hideSelectionToolbarForSnapshot() {
    this.#bookmarkManager?.hideSelectionToolbar?.();
  }

  /** Native reply: the pre-turn spread snapshot is ready (or failed). */
  spreadCurlCaptured(id, ok) {
    this.#spreadCurl.captured(id, ok);
  }

  get #nativeSpreadCurl() {
    return this.#usesSpread
      && this.#pageTurnAnimator.effectiveStyle === "curl"
      && !this.#pageTurnAnimator.readAloudActive
      && this.#spreadCurl.available;
  }

  #applyCoverRecto() {
    const on = this.#usesSpread && this.#sectionIndex === 0;
    this.#sectionDoc?.documentElement?.toggleAttribute?.(COVER_RECTO_ATTRIBUTE, on);
  }

  #spreadPosition() {
    return `${this.#sectionIndex}:${Math.round(this.#view?.renderer?.start ?? 0)}`;
  }

  /**
   * Foliate fires page-flip before relocate. Commit a swipe curl only once it rests
   * on a real page (not a section-edge pad); a snap with no flip is a cancelled turn.
   */
  #settleSwipeCurl(detail) {
    if (!this.#swipeCurlId) return;
    if (!this.#swipeCommitPending) {
      if (detail?.reason === "snap") this.#endSwipeCurl(false);
      return;
    }
    const renderer = this.#view?.renderer;
    const page = renderer?.page ?? 1;
    const pages = renderer?.pages ?? 3;
    if (page >= 1 && page <= pages - 2) this.#endSwipeCurl(true);
  }

  #endSwipeCurl(commit) {
    const id = this.#swipeCurlId;
    this.#swipeCurlId = 0;
    this.#swipeCommitPending = false;
    if (commit) this.#spreadCurl.commit(id);
    else this.#spreadCurl.cancel(id);
  }

  #attachEventListeners() {
    this.#view.addEventListener("relocate", ({ detail }) => {
      this.#settleSwipeCurl(detail);
      this.#reportRelocate(detail);
    });

    this.#view.addEventListener("page-flip", ({ detail }) => {
      this.#holdArbiter.cancelPending();
      if (this.#swipeCurlId) this.#swipeCommitPending = true;
      this.#reportPageFlip(detail);
    });

    const animatorPhase = () => this.#pageTurnAnimator.phase;
    const tapRouter = new ReaderTapRouter({
      hasAudioNarration: () => this.#hasAudioNarration,
      isTurnActive: () => animatorPhase() === "pending" || animatorPhase() === "curling",
      isTurnIdle: () => animatorPhase() === "idle",
      hasSelection: (doc) => {
        const selection = doc.getSelection?.();
        return !!selection && !selection.isCollapsed;
      },
      getZone: (event) => this.#getClickZone(event),
      onMargin: (zone) => this.#handleMarginClickNavigation(zone),
      onCenter: () => this.#reportOverlayToggle(),
      onSeek: (event, doc, index) => this.#handleDoubleClick(event, index, doc),
    });
    this.#tapRouter = tapRouter;

    this.#view.addEventListener("load", ({ detail }) => {
      const { doc, index } = detail;
      if (doc) {
        // First, so its capture listeners run before every other handler.
        this.#holdArbiter.attach(doc);
        this.#sectionDoc = doc;
        this.#sectionIndex = index;
        this.#applyCoverRecto();

        let isDragging = false;
        // iOS synthesizes click after touchend; mouse-only isDragging misses swipes,
        // so a page-turn was toggling reader chrome (progress/footer) mid-gesture.
        let touchMoved = false;
        let touchStartX = 0;
        let touchStartY = 0;
        let swipeShown = false;

        doc.addEventListener("touchstart", (event) => {
          touchMoved = false;
          swipeShown = false;
          const t = event.touches?.[0];
          if (t) {
            touchStartX = t.screenX ?? t.clientX;
            touchStartY = t.screenY ?? t.clientY;
          }
          // Snapshot the spread before Foliate starts scrolling under the finger.
          if (this.#nativeSpreadCurl && event.touches?.length === 1) {
            this.#swipeCommitPending = false;
            this.#swipeCurlId = this.#spreadCurl.capture();
          }
        }, { passive: true });

        // On iOS WebKit, click events may not bubble to `doc` when tapping blank
        // body/html space unless the container is marked clickable.
        if (navigator.maxTouchPoints > 0) {
          if (doc.documentElement) doc.documentElement.style.cursor = "pointer";
          if (doc.body) doc.body.style.cursor = "pointer";
        }

        doc.addEventListener("touchmove", (event) => {
          const selection = doc.getSelection?.();
          const selecting = this.#hasMeaningfulSelection(selection);
          if (selecting) {
            event.stopPropagation();
          }
          const t = event.touches?.[0];
          if (t) {
            const dx = (t.screenX ?? t.clientX) - touchStartX;
            const dy = (t.screenY ?? t.clientY) - touchStartY;
            if (dx * dx + dy * dy > 25) touchMoved = true;
            if (touchMoved && !swipeShown && this.#swipeCurlId) {
              swipeShown = true;
              if (selecting || Math.abs(dx) <= Math.abs(dy)) this.#endSwipeCurl(false);
              // Dragging left always reveals the page on the right, in LTR and RTL.
              else this.#spreadCurl.show(this.#swipeCurlId, dx < 0);
            }
          }
        }, { capture: true, passive: true });

        doc.addEventListener("touchend", () => {
          if (this.#swipeCurlId && !swipeShown) this.#endSwipeCurl(false);
        }, { passive: true });

        doc.addEventListener("keydown", (event) => {
          this.#handleKeyDown(event);
        }, { capture: true });

        doc.addEventListener("mousedown", () => {
          isDragging = false;
        });

        doc.addEventListener("mousemove", (e) => {
          if (e.buttons === 1) {
            isDragging = true;
          }
        });

        doc.addEventListener("click", (event) => {
          if (isDragging || touchMoved) {
            isDragging = false;
            touchMoved = false;
            return;
          }
          const selection = doc.getSelection?.();
          if (selection && !selection.isCollapsed && !this.#hasMeaningfulSelection(selection)) {
            // Accidental selection on blank/image/empty content (where no text toolbar
            // appears): clear it so it cannot lock the user out of toggling controls.
            selection.removeAllRanges();
          }
          tapRouter.click(event, doc);
        });

        doc.addEventListener("dblclick", (event) => {
          tapRouter.dblclick(event, doc, index);
        });

        this.#markAlignableText(doc);
        this.#bookmarkManager.setupSection(index, doc);
        // Iframe touches do not bubble to the paginator host; observe each
        // section document so manual swipe lifecycle reaches PageTurnAnimator.
        this.#pageTurnAnimator.observeDocument(doc);
      }
    });

    debugLog("FoliateManager", "Event listeners attached");
  }

  // Books set text-align on their own classes, which outranks a bare element
  // selector, so the alignment setting alone can never win. Tag the elements
  // whose current alignment is not an explicit center/right, and let the
  // tagged rule carry !important; anything the book deliberately centers
  // (chapter heads, scene breaks) keeps its alignment.
  #markAlignableText(doc) {
    const win = doc.defaultView;
    if (!win) return;

    for (const el of doc.querySelectorAll("p, li, blockquote, dd")) {
      const align = win.getComputedStyle(el).textAlign;
      if (align === "center" || align === "right" || align === "end") continue;
      el.classList.add("silveran-align");
    }
  }

  #handleKeyDown(event) {
    if (event.defaultPrevented || event.metaKey || event.ctrlKey || event.altKey) return;

    const target = event.target;
    const tagName = target?.tagName?.toLowerCase?.();
    if (target?.isContentEditable || tagName === "input" || tagName === "textarea" || tagName === "select") {
      return;
    }

    // iPad hardware keyboard: route left/right arrows through the same EPM path as
    // macOS arrow keys (Swift handleUserNavLeft/Right). WKWebView swallows hardware
    // keys on iOS so SwiftUI's onKeyPress (used on macOS) never fires over the
    // webview; this keydown listener is the only reliable capture point, and
    // MarginClickNav is the existing bridge into the EPM. Gated to touch devices
    // (maxTouchPoints is 0 on the AppKit macOS build) so macOS keeps using its
    // native onKeyPress and we never double-navigate. Raw direction is sent so it
    // matches macOS arrow keys exactly, bypassing the RTL flip that tap zones use.
    if (navigator.maxTouchPoints > 0 && (event.key === "ArrowLeft" || event.key === "ArrowRight")) {
      event.preventDefault();
      event.stopPropagation();
      window.webkit?.messageHandlers?.MarginClickNav?.postMessage({
        direction: event.key === "ArrowLeft" ? "left" : "right",
      });
      return;
    }

    // iPad: up/down skip a sentence for readalouds, matching macOS arrow keys
    // (Swift handlePrevSentence/handleNextSentence via SentenceSkip). Gated to
    // audio narration only, and works in both paginated and scrolling modes -
    // unlike the macOS-only block below, which is restricted to scrolling mode
    // because that is the only case where macOS needs JS to intercept up/down
    // before the page scrolls. Touch-gated so macOS keeps its native onKeyPress.
    if (
      navigator.maxTouchPoints > 0 &&
      this.#hasAudioNarration &&
      (event.key === "ArrowUp" || event.key === "ArrowDown")
    ) {
      event.preventDefault();
      event.stopPropagation();
      window.webkit?.messageHandlers?.SentenceSkip?.postMessage({
        direction: event.key === "ArrowUp" ? "previous" : "next",
      });
      return;
    }

    if (!this.#scrollingMode || !this.#hasAudioNarration) return;
    if (event.key !== "ArrowUp" && event.key !== "ArrowDown") return;

    event.preventDefault();
    event.stopPropagation();

    window.webkit?.messageHandlers?.SentenceSkip?.postMessage({
      direction: event.key === "ArrowUp" ? "previous" : "next",
    });
  }

  #reportRelocate(detail) {
    debugLog("trace", "[FM2] Relocate event");

    if (!detail || !detail.cfi) {
      console.warn("[FM2] Relocate event missing detail or CFI");
      return;
    }

    this.#bookmarkManager.redrawAllOverlayers();

    this.#lastRelocateRange = detail.range || null;
    debugLog("trace", "[FM2] Stored relocate range:", this.#lastRelocateRange ? "available" : "null");

    const sectionIndex = detail.section?.current;
    const isScrolled = this.#view?.renderer?.scrolled === true;
    const rawPage = isScrolled ? null : this.#view?.renderer?.page;
    const rawPages = isScrolled ? null : this.#view?.renderer?.pages;

    const { pageIndex, totalPages } = reportedPages(rawPage, rawPages, this.#usesSpread);

    // Let the toolbar dismiss itself only on a genuine page/section move; the
    // "anchor" / "snap" relocate stream that fires while selecting must not.
    this.#bookmarkManager.handleRelocate(`${sectionIndex}:${pageIndex}`);

    const href = sectionIndex != null
      ? this.#view?.book?.sections?.[sectionIndex]?.id || null
      : null;

    debugLog("overlay", "[FM2] Relocate - section:", sectionIndex, "page:", pageIndex, "/", totalPages, "href:", href);

    let bookFraction = detail.fraction;
    if (!Number.isFinite(bookFraction) && detail.section?.current != null && detail.section?.total > 0) {
      bookFraction = detail.section.current / detail.section.total;
    }

    let chapterFraction = null;
    const sectionFractions = this.#view?.getSectionFractions?.() || [];
    if (Number.isFinite(detail.fraction) && sectionIndex != null) {
      const sectionStart = sectionFractions[sectionIndex] || 0;
      const sectionEnd = sectionFractions[sectionIndex + 1] || 1;
      const sectionSize = sectionEnd - sectionStart;
      chapterFraction = sectionSize > 0 ? (detail.fraction - sectionStart) / sectionSize : 0;
    }

    const payload = {
      sectionIndex: sectionIndex,
      pageIndex: pageIndex,
      totalPages: totalPages,
      href: href,
      cfi: detail.cfi,
      fraction: bookFraction,
      chapterFraction: chapterFraction,
      title: detail.tocItem?.label || null,
      flow: isScrolled ? "scrolled" : "paginated",
      reason: detail.reason || null,
    };

    window.webkit?.messageHandlers?.Relocated?.postMessage(payload);
    this.#pageTurnAnimator.notifyPageSettled();

    if (this.#pendingHighlight) {
      const { sectionIndex: pendingSectionIndex, textId } = this.#pendingHighlight;
      debugLog("FoliateManager", `Checking pending highlight: section=${pendingSectionIndex}, textId=${textId}`);
      setTimeout(() => {
        this.highlightFragment(pendingSectionIndex, textId);
      }, 50);
    }
  }

  #reportBookStructureReady() {
    const bookSections = this.#view?.book?.sections || [];

    const sections = bookSections.map((section, index) => {
      return {
        index: index,
        id: section.id,
        label: null,
        level: null,
        mediaOverlay: [],
      };
    });

    debugLog("FoliateManager", "Book structure ready -", sections.length, "sections");

    const rawFractions = this.#view?.getSectionFractions?.() || [];
    const sectionFractions = Array.isArray(rawFractions)
      ? rawFractions.map((value) =>
          Number.isFinite(value) ? Math.max(0, Math.min(1, value)) : 0,
        )
      : [];

    const payload = { sections, sectionFractions };
    window.webkit?.messageHandlers?.BookStructureReady?.postMessage(payload);
  }

  #reportOverlayToggle() {
    // Page-turn gestures must not reveal reader chrome.
    if (this.#pageTurnAnimator.phase !== "idle") return;
    window.webkit?.messageHandlers?.OverlayToggled?.postMessage({});
  }

  /**
   * Swift → JS immersive controls state. Until this arrives the hold arbiter is
   * inert, so a late bridge keeps the legacy long-press selection.
   * @param {{immersive: boolean, selectionMode: boolean}} state
   */
  setReaderControls(state) {
    const immersive = !!state?.immersive && navigator.maxTouchPoints > 0;
    const selectionMode = !!state?.selectionMode;
    this.#holdArbiter.setState({ immersive, selectionMode });
    if (immersive && !selectionMode) this.#bookmarkManager?.hideSelectionToolbar?.();
  }

  #handleReaderHold() {
    this.#pageTurnAnimator.releaseForHold();
    if (this.#swipeCurlId) this.#endSwipeCurl(false);
    this.#tapRouter?.cancel();
    window.webkit?.messageHandlers?.ReaderChromeReveal?.postMessage({});
  }

  /** The held contact's touchend never reaches Foliate; settle back in place. */
  #handleReaderHoldRelease() {
    const renderer = this.#view?.renderer;
    if (renderer && !renderer.scrolled) renderer.snap?.(0, 0);
  }

  /** Keep wrap/html host opaque with the reader paper color. */
  #applyHostPaperBackground() {
    const color = this.#backgroundColor;
    if (!color || typeof document === "undefined") return;
    try {
      document.documentElement.style.backgroundColor = color;
      document.body.style.backgroundColor = color;
      const host = document.getElementById("reader-container");
      if (host) host.style.backgroundColor = color;
      const view = this.#view;
      if (view?.style) view.style.backgroundColor = color;
    } catch {
      /* ignore */
    }
  }

  /**
   * Map a click inside a scrolled section iframe to its true horizontal screen
   * zone ("left" | "right" | "center"). Using frameLeft + event.clientX keeps
   * tap zones aligned to the visible viewport across every page and iPad spread.
   */
  #getClickZone(event) {
    if (!this.#enableMarginClickNavigation) return "center";
    const doc =
      event?.currentTarget?.nodeType === 9
        ? event.currentTarget
        : event?.target?.ownerDocument;
    const frameEl = doc?.defaultView?.frameElement;
    const frameLeft = frameEl?.getBoundingClientRect?.().left ?? 0;
    const viewportWidth =
      window.innerWidth || document.documentElement?.clientWidth || 1;
    let viewportX = frameLeft + (event?.clientX ?? 0);
    if (!frameEl && !this.#usesSpread) {
      const pageWidth = this.#singleColumnMode
        ? viewportWidth
        : Math.max(1, Math.floor(viewportWidth / 2));
      viewportX = ((event?.clientX ?? 0) % pageWidth + pageWidth) % pageWidth;
      const marginZone = pageWidth * 0.18;
      if (viewportX < marginZone) return "left";
      if (viewportX > pageWidth - marginZone) return "right";
      return "center";
    }
    const marginZonePercent = 0.18;
    const leftZone = viewportWidth * marginZonePercent;
    const rightZone = viewportWidth * (1 - marginZonePercent);
    if (viewportX < leftZone) return "left";
    if (viewportX > rightZone) return "right";
    return "center";
  }

  #handleSingleClick(event) {
    const zone = this.#getClickZone(event);
    if (zone === "left" || zone === "right") {
      this.#handleMarginClickNavigation(zone);
    } else {
      this.#reportOverlayToggle();
    }
  }

  #handleMarginClickNavigation(direction) {
    if (!this.#view) {
      console.warn("[FM2] Margin click navigation but view not initialized");
      return;
    }

    const isRtl = this.#view?.book?.dir === "rtl";
    const effectiveDirection = isRtl
      ? (direction === "left" ? "right" : "left")
      : direction;

    // Don't navigate here - let Swift handle it through EPM like arrow keys
    window.webkit?.messageHandlers?.MarginClickNav?.postMessage({
      direction: effectiveDirection,
    });
  }

  #reportPageFlip(detail) {
    if (!detail) {
      console.warn("[FM2] Page flip event missing detail");
      return;
    }

    const fromPage = Number.isFinite(detail.fromPage) ? detail.fromPage : null;
    const toPage = Number.isFinite(detail.toPage) ? detail.toPage : null;

    if (fromPage == null || toPage == null || fromPage === toPage) {
      debugLog("FoliateManager", "Ignoring page flip with invalid page numbers", detail);
      return;
    }

    const delta = toPage - fromPage;
    const isRtl = this.#view?.book?.dir === "rtl";
    let direction = delta > 0 ? "right" : "left";
    if (isRtl) {
      direction = direction === "right" ? "left" : "right";
    }

    debugLog("FoliateManager", "Posting PageFlipped message to Swift", direction);

    window.webkit?.messageHandlers?.PageFlipped?.postMessage({
      direction: direction,
      fromPage: fromPage,
      toPage: toPage,
      delta: delta,
      isRtl: !!isRtl,
    });
  }

  #hasRenderedContents() {
    const contents = this.#view?.renderer?.getContents?.();
    return Array.isArray(contents) && contents.length > 0;
  }

  #resolveFallbackSectionId(href) {
    if (!href || typeof href !== "string") return null;
    const sections = this.#view?.book?.sections || [];
    if (!sections.length) return null;

    const [rawPath, fragment] = href.split("#", 2);
    const cleanedPath = rawPath.replace(/^\/+/, "");
    const basename = cleanedPath.split("/").pop();

    const matched =
      sections.find(s => s?.id === cleanedPath) ||
      sections.find(s => typeof s?.id === "string" && s.id.endsWith(`/${cleanedPath}`)) ||
      (basename ? sections.find(s => typeof s?.id === "string" && s.id.split("/").pop() === basename) : null);

    if (!matched?.id) return null;
    return fragment ? `${matched.id}#${fragment}` : matched.id;
  }

  goToStart() {
    void this.#goToStartAsync();
  }

  async #goToStartAsync() {
    debugLog("FoliateManager", "goToStart()");
    if (!this.#view) {
      console.warn("[FM2] goToStart() called but view not initialized");
      return;
    }

    try {
      if (typeof this.#view.init === "function") {
        await this.#view.init({});
      } else {
        await this.#view.goTo(0);
      }
    } catch (error) {
      console.warn("[FM2] goToStart() primary init failed, trying section 0:", error);
    }

    if (!this.#hasRenderedContents()) {
      try {
        await this.#view.goTo(0);
      } catch (error) {
        console.warn("[FM2] goToStart() goTo(0) fallback failed:", error);
      }
    }

    if (!this.#hasRenderedContents() && typeof this.#view.goRight === "function") {
      try {
        await this.#view.goRight();
      } catch (error) {
        console.warn("[FM2] goToStart() goRight() fallback failed:", error);
      }
    }
  }

  goLeft() {
    debugLog("FoliateManager", "goLeft()");
    if (!this.#view) {
      console.warn("[FM2] goLeft() called but view not initialized");
      return;
    }
    if (this.#nativeSpreadCurl) {
      void this.#spreadCurl.turn(false, () => this.#view.goLeft(), () => this.#spreadPosition());
      return;
    }
    void this.#pageTurnAnimator.performTurn({
      direction: "left",
      navigate: () => this.#view.goLeft(),
      position: () => this.#spreadPosition(),
    });
  }

  goRight() {
    debugLog("FoliateManager", "goRight()");
    if (!this.#view) {
      console.warn("[FM2] goRight() called but view not initialized");
      return;
    }
    if (!this.#hasRenderedContents()) {
      this.goToStart();
      return;
    }
    if (this.#nativeSpreadCurl) {
      void this.#spreadCurl.turn(true, () => this.#view.goRight(), () => this.#spreadPosition());
      return;
    }
    void this.#pageTurnAnimator.performTurn({
      direction: "right",
      navigate: () => this.#view.goRight(),
      position: () => this.#spreadPosition(),
    });
  }

  goTo(href) {
    void this.#goToAsync(href);
  }

  async #goToAsync(href) {
    debugLog("FoliateManager", "goTo() - href:", href);
    if (!this.#view) {
      console.warn("[FM2] goTo() called but view not initialized");
      return;
    }

    const hadContents = this.#hasRenderedContents();
    let targetResult = null;
    try {
      if (href != null && href !== "") {
        targetResult = await this.#view.goTo(href);
      }
    } catch (error) {
      console.warn("[FM2] goTo() failed for href:", href, error);
    }

    if (!targetResult && !this.#hasRenderedContents()) {
      const fallbackHref = this.#resolveFallbackSectionId(href);
      if (fallbackHref && fallbackHref !== href) {
        debugLog("FoliateManager", "Retrying goTo() with resolved section href:", fallbackHref);
        try {
          targetResult = await this.#view.goTo(fallbackHref);
        } catch (error) {
          console.warn("[FM2] goTo() fallback href failed:", fallbackHref, error);
        }
      }
    }

    if (!hadContents && !this.#hasRenderedContents()) {
      console.warn("[FM2] goTo() rendered no contents; falling back to start of book");
      await this.#goToStartAsync();
    }
  }

  async goToFractionInSection(sectionIndex, fraction) {
    debugLog("FoliateManager", `goToFractionInSection(${sectionIndex}, ${fraction})`);
    if (!this.#view) {
      console.warn("[FM2] goToFractionInSection() called but view not initialized");
      return;
    }
    if (typeof sectionIndex !== 'number' || typeof fraction !== 'number' ||
        !Number.isFinite(sectionIndex) || !Number.isFinite(fraction)) {
      console.warn("[FM2] goToFractionInSection() - invalid parameters");
      if (!this.#hasRenderedContents()) {
        await this.#goToStartAsync();
      }
      return;
    }

    const sectionCount = this.#view?.book?.sections?.length ?? 0;
    const clampedIndex = sectionCount > 0
      ? Math.max(0, Math.min(sectionCount - 1, Math.trunc(sectionIndex)))
      : Math.max(0, Math.trunc(sectionIndex));
    const clampedFraction = Math.max(0, Math.min(1, fraction));

    const hadContents = this.#hasRenderedContents();
    try {
      await this.#view.goToFractionInSection(clampedIndex, clampedFraction);
    } catch (error) {
      console.warn("[FM2] goToFractionInSection() failed:", error);
    }

    if (!hadContents && !this.#hasRenderedContents()) {
      console.warn("[FM2] goToFractionInSection() rendered no contents; falling back to start");
      await this.#goToStartAsync();
    }
  }

  async goToBookFraction(bookFraction) {
    debugLog("FoliateManager", `goToBookFraction(${bookFraction})`);
    if (!this.#view) {
      console.warn("[FM2] goToBookFraction() called but view not initialized");
      return;
    }
    if (typeof bookFraction !== "number" || !Number.isFinite(bookFraction)) {
      console.warn("[FM2] goToBookFraction() - invalid fraction");
      if (!this.#hasRenderedContents()) {
        await this.#goToStartAsync();
      }
      return;
    }

    const sectionFractions = this.#view?.getSectionFractions?.() || [];

    if (bookFraction <= 0) {
      return this.goToFractionInSection(0, 0);
    }
    if (bookFraction >= 1) {
      const lastIdx = Math.max(0, sectionFractions.length - 2);
      return this.goToFractionInSection(lastIdx, 1);
    }

    let sectionIndex = sectionFractions.findIndex(x => x > bookFraction) - 1;
    if (sectionIndex < 0) sectionIndex = 0;

    const sectionStart = sectionFractions[sectionIndex] || 0;
    const sectionEnd = sectionFractions[sectionIndex + 1] || 1;
    const sectionSize = sectionEnd - sectionStart;
    const fractionInSection = sectionSize > 0
      ? (bookFraction - sectionStart) / sectionSize
      : 0;

    return this.goToFractionInSection(sectionIndex, fractionInSection);
  }

  getCurrentLocation() {
    if (!this.#view) {
      console.warn("[FM2] getCurrentLocation() called but view not initialized");
      return null;
    }

    const pageIndex = this.#view.renderer?.page;
    const fraction = this.#view.renderer?.getOverallProgress?.();

    debugLog("FoliateManager", "getCurrentLocation() - page:", pageIndex, "fraction:", fraction);

    return {
      pageIndex: pageIndex,
      fraction: fraction,
    };
  }

  updateStyles(jsonString) {
    // Don't log full jsonString - customCSS contains huge base64 font data
    try {
      const parsed = JSON.parse(jsonString);
      const { customCSS, ...rest } = parsed;
      debugLog("FoliateManager", "updateStyles()", rest, customCSS ? `[customCSS: ${customCSS.length} chars]` : "");
    } catch {
      debugLog("FoliateManager", "updateStyles() - parse failed");
    }

    if (!this.#view) {
      console.warn("[FM2] updateStyles() called but view not initialized");
      return;
    }

    let styles;
    try {
      styles = JSON.parse(jsonString);
    } catch (error) {
      console.error("[FM2] Failed to parse styles JSON:", error);
      return;
    }

    if (styles.fontSize !== undefined && styles.fontSize !== null) {
      this.#fontSize = styles.fontSize;
    }
    if (styles.fontFamily !== undefined && styles.fontFamily !== null) {
      this.#fontFamily = styles.fontFamily;
    }
    if (styles.lineSpacing !== undefined && styles.lineSpacing !== null) {
      this.#lineSpacing = styles.lineSpacing;
    }
    if (styles.isDarkMode !== undefined && styles.isDarkMode !== null) {
      this.#isDarkMode = styles.isDarkMode;
    }
    if (styles.marginLeftRight !== undefined && styles.marginLeftRight !== null) {
      this.#marginLeftRight = styles.marginLeftRight;
    }
    if (styles.marginTopBottom !== undefined && styles.marginTopBottom !== null) {
      this.#marginTopBottom = styles.marginTopBottom;
    }
    if (styles.wordSpacing !== undefined && styles.wordSpacing !== null) {
      this.#wordSpacing = styles.wordSpacing;
    }
    if (styles.letterSpacing !== undefined && styles.letterSpacing !== null) {
      this.#letterSpacing = styles.letterSpacing;
    }
    if (styles.textAlign !== undefined && styles.textAlign !== null) {
      this.#textAlign = styles.textAlign;
    }
    if (styles.highlightColor !== undefined && styles.highlightColor !== null) {
      this.#highlightColor = styles.highlightColor;
      this.#refreshReadaloudHighlight();
    }
    if (styles.highlightThickness !== undefined && styles.highlightThickness !== null) {
      this.#highlightThickness = styles.highlightThickness;
      this.#bookmarkManager.setHighlightThickness(styles.highlightThickness);
    }
    if (styles.readaloudHighlightMode !== undefined && styles.readaloudHighlightMode !== null) {
      this.#readaloudHighlightMode = styles.readaloudHighlightMode;
      this.#refreshReadaloudHighlight();
    }
    if ("backgroundColor" in styles) {
      this.#backgroundColor = styles.backgroundColor;
    }
    if ("foregroundColor" in styles) {
      this.#foregroundColor = styles.foregroundColor;
    }
    if ("customCSS" in styles) {
      this.#customCSS = styles.customCSS;
    }
    if (styles.singleColumnMode !== undefined && styles.singleColumnMode !== null) {
      this.#singleColumnMode = styles.singleColumnMode;
    }
    if (styles.scrollingMode !== undefined && styles.scrollingMode !== null) {
      this.#scrollingMode = styles.scrollingMode;
    }
    if (styles.pageTurnStyle !== undefined && styles.pageTurnStyle !== null) {
      const valid = ["slide", "curl", "instant"];
      this.#pageTurnStyle = valid.includes(styles.pageTurnStyle)
        ? styles.pageTurnStyle
        : "slide";
      this.#pageTurnAnimator.setStyle(this.#pageTurnStyle);
    }
    if (styles.reduceMotion !== undefined && styles.reduceMotion !== null) {
      this.#pageTurnAnimator.setReduceMotion(styles.reduceMotion);
    }
    if (styles.hasAudioNarration !== undefined && styles.hasAudioNarration !== null) {
      this.#hasAudioNarration = styles.hasAudioNarration;
    }
    if (styles.enableMarginClickNavigation !== undefined && styles.enableMarginClickNavigation !== null) {
      this.#enableMarginClickNavigation = styles.enableMarginClickNavigation;
    }
    if (styles.userHighlightMode !== undefined && styles.userHighlightMode !== null) {
      this.#bookmarkManager.setHighlightMode(styles.userHighlightMode);
    }
    // Native decides the iPad landscape spread from the measured reader container.
    // Re-rendering keeps Foliate's anchor, so the CFI survives rotation.
    if (styles.spreadMode !== undefined && styles.spreadMode !== null && !!styles.spreadMode !== this.#spreadMode) {
      this.#spreadMode = !!styles.spreadMode;
      this.#spreadCurl.cancel();
      this.#pageTurnAnimator.setNativeSpread(this.#spreadMode && this.#spreadCurl.available);
    }
    this.#spreadCurl.fillColor = this.#backgroundColor;
    this.#pageTurnAnimator.invalidateCachedSnapshot();

    this.#applyStylesToRenderer();
    this.#refreshReadaloudHighlight();
    this.#pageTurnAnimator.notifyPageSettled();
  }

  #applyStylesToRenderer() {
    if (!this.#view.renderer) {
      console.warn("[FM2] No renderer found, cannot apply styles");
      return;
    }

    const mediaActiveClass =
      this.#view?.book?.media?.activeClass || "epub-media-overlay-active";

    debugLog("FoliateManager", "Applying styles to renderer:", {
      fontSize: this.#fontSize,
      fontFamily: this.#fontFamily,
      backgroundColor: this.#backgroundColor,
      foregroundColor: this.#foregroundColor,
    });

    this.#view.renderer.setStyles?.(
      getCSS({
        lineSpacing: this.#lineSpacing,
        textAlign: this.#textAlign,
        hyphenate: true,
        mediaActiveClass,
        fontSize: this.#fontSize,
        fontFamily: this.#fontFamily,
        // Spread margins come from the paginator (48 outer / 32 gutter), not per-column padding.
        marginLeftRight: this.#usesSpread ? 0 : this.#marginLeftRight,
        marginTopBottom: this.#marginTopBottom,
        wordSpacing: this.#wordSpacing,
        letterSpacing: this.#letterSpacing,
        highlightColor: this.#highlightColor,
        backgroundColor: this.#backgroundColor,
        foregroundColor: this.#foregroundColor,
        customCSS: this.#customCSS,
      }),
    );

    // Paint the host document (outside section iframes) so WKWebView snapshots
    // do not capture transparent Foliate gutters that JPEG encodes as black.
    this.#applyHostPaperBackground();

    const flow = this.#scrollingMode ? "scrolled" : "paginated";
    this.#view.renderer.setAttribute("flow", flow);
    debugLog("FoliateManager", `Set flow to ${flow}`);
    if (this.#scrollingMode) {
      this.#pageTurnAnimator.cancel({ reason: "scrolling-mode", durationMs: 0 });
    }

    this.#applyCoverRecto();
    const columnCount = this.#usesSpread
      ? "2"
      : (this.#singleColumnMode || this.#scrollingMode) ? "1" : "2";
    this.#view.renderer.setAttribute("max-column-count", columnCount);
    debugLog("FoliateManager", `Set max-column-count to ${columnCount}`);

    const marginPx = Math.round((this.#marginTopBottom / 100) * 800);
    this.#view.renderer.setAttribute("margin", `${marginPx}px`);
    debugLog("FoliateManager", `Set margin to ${marginPx}px`);

    this.#view.renderer.setAttribute("gap", "0%");
    this.#attachPageTurnAnimator();
    this.#pageTurnAnimator.applyToRenderer(this.#view.renderer);
    debugLog(
      "FoliateManager",
      `Page turn style ${this.#pageTurnStyle} (effective ${this.#pageTurnAnimator.effectiveStyle})`,
    );
    this.#updateMaxInlineSize();

    if (!this.#resizeHandler) {
      this.#resizeHandler = () => {
        this.#spreadCurl.cancel();
        this.#pageTurnAnimator.invalidateCachedSnapshot();
        this.#updateMaxInlineSize();
        this.#pageTurnAnimator.notifyPageSettled();
      };
      window.addEventListener("resize", this.#resizeHandler);
    }

    this.#view.renderer.render?.();
  }

  get #usesSpread() {
    return this.#spreadMode && !this.#scrollingMode;
  }

  #updateMaxInlineSize() {
    if (!this.#view?.renderer) return;
    if (!Number.isFinite(window.innerWidth) || window.innerWidth <= 0) return;

    if (this.#usesSpread) {
      // max-inline-size last: it is the attribute that triggers a re-render.
      const attrs = spreadRendererAttributes(window.innerWidth);
      for (const name of ["gap", "max-column-count", "max-inline-size"]) {
        this.#view.renderer.setAttribute(name, attrs[name]);
      }
    } else if (this.#singleColumnMode || this.#scrollingMode) {
      this.#view.renderer.setAttribute("max-inline-size", `${window.innerWidth}px`);
    } else {
      this.#view.renderer.setAttribute("max-inline-size", `${Math.floor(window.innerWidth / 2)}px`);
    }
  }

  #extractAnchorFromCFI(cfi) {
    const id = anchorFromCFI(cfi);
    if (id) debugLog("FoliateManager", `Extracted anchor from CFI: ${id}`);
    return id;
  }

  #handleDoubleClick(event, sectionIndex, doc) {
    debugLog("FoliateManager", `Double-click detected in section ${sectionIndex}`);

    const { range, selection } = resolveSeekRange(doc, event) ?? {};
    if (!range) {
      console.warn("[FM2] No range from double-click");
      return;
    }

    let cfi = null;
    if (typeof this.#view.getCFI === 'function') {
      try {
        cfi = this.#view.getCFI(sectionIndex, range);
        debugLog("FoliateManager", `Got CFI from double-click: ${cfi}`);
      } catch (error) {
        console.warn("[FM2] Failed to get CFI from double-click:", error);
        return;
      }
    }

    if (!cfi) {
      console.warn("[FM2] Could not determine CFI from double-click");
      return;
    }

    const anchor = this.#extractAnchorFromCFI(cfi);
    if (!anchor) {
      console.warn("[FM2] Could not extract anchor from CFI:", cfi);
      return;
    }

    debugLog("FoliateManager", `Sending seek event: section=${sectionIndex}, anchor=${anchor}`);
    this.#reportSeekEvent(sectionIndex, anchor);

    selection?.removeAllRanges();
  }

  #reportSeekEvent(sectionIndex, anchor) {
    debugLog("FoliateManager", `Reporting seek event to Swift: section=${sectionIndex}, anchor=${anchor}`);

    window.webkit?.messageHandlers?.mediaOverlaySeek?.postMessage({
      sectionIndex: sectionIndex,
      anchor: anchor
    });
  }

  getFullyVisibleElementIds() {
    const range = this.#lastRelocateRange;
    if (!range) {
      console.warn("[FM2] getFullyVisibleElementIds: No range available");
      return [];
    }

    const doc = range.startContainer?.ownerDocument || range.commonAncestorContainer?.ownerDocument;
    if (!doc) {
      console.warn("[FM2] getFullyVisibleElementIds: Could not get document from range");
      return [];
    }

    const ids = [];
    try {
      const allElements = doc.querySelectorAll('[id]');

      for (const el of allElements) {
        if (!range.intersectsNode(el)) continue;

        const nodeRange = doc.createRange();
        try {
          nodeRange.selectNodeContents(el);

          const startsAfterRangeStart = range.compareBoundaryPoints(Range.START_TO_START, nodeRange) <= 0;
          const endsBeforeRangeEnd = range.compareBoundaryPoints(Range.END_TO_END, nodeRange) >= 0;

          if (startsAfterRangeStart && endsBeforeRangeEnd) {
            ids.push(el.id);
          }
        } finally {
          nodeRange.detach?.();
        }
      }

      debugLog("FoliateManager", `Found ${ids.length} fully visible element IDs`);
    } catch (err) {
      console.warn("[FM2] getFullyVisibleElementIds failed:", err);
    }

    return ids;
  }

  getFirstVisiblePosition() {
    const ids = this.getFullyVisibleElementIds();
    if (!ids.length) {
      debugLog("FoliateManager", "getFirstVisiblePosition: No visible elements");
      return null;
    }

    const firstId = ids[0];
    const range = this.#lastRelocateRange;
    const doc = range?.startContainer?.ownerDocument || range?.commonAncestorContainer?.ownerDocument;
    if (!doc) return null;

    const el = doc.getElementById(firstId);
    if (!el) return null;

    const contents = this.#view?.renderer?.getContents?.() || [];
    const content = contents.find(c => c.doc === doc);
    const sectionIndex = content?.index ?? 0;
    const href = this.#view?.book?.sections?.[sectionIndex]?.id || "";
    const title = this.#view?.book?.toc?.find((t) => t.href?.startsWith(href))?.label || null;

    const elRange = doc.createRange();
    elRange.selectNodeContents(el);
    const cfi = this.#view?.getCFI?.(sectionIndex, elRange) || null;
    const text = el.textContent?.trim()?.substring(0, 150) || firstId;

    debugLog("FoliateManager", `getFirstVisiblePosition: id=${firstId}, section=${sectionIndex}`);

    return { sectionIndex, cfi, text, href, title, elementId: firstId };
  }

  // MARK: - Highlight methods (Swift controls audio directly)

  #getReadaloudOverlayer(sectionIndex, doc) {
    const existingOverlayer = this.#readaloudOverlayers.get(sectionIndex);
    if (existingOverlayer && doc.contains(existingOverlayer.element)) {
      return existingOverlayer;
    }

    const overlayer = new Overlayer();
    const container = doc.body || doc.documentElement;
    overlayer.element.style.overflow = "visible";
    container.appendChild(overlayer.element);
    this.#readaloudOverlayers.set(sectionIndex, overlayer);
    return overlayer;
  }

  #drawReadaloudHighlight(rects, options = {}) {
    const { color, thickness = 1, underline = false, writingMode } = options;
    const scale = (Number.isFinite(thickness) && thickness > 0) ? thickness : 1;
    const rectList = Array.from(rects).filter(rect => rect.width > 0 && rect.height > 0);
    if (!rectList.length) {
      return Overlayer.highlight([], { color });
    }

    if (underline) {
      const avgHeight = rectList.reduce((sum, rect) => sum + rect.height, 0) / rectList.length;
      const baseWidth = Math.max(1, avgHeight * 0.08);
      const width = baseWidth * scale;
      return Overlayer.underline(rectList, { color, width, writingMode });
    }

    const adjustedRects = rectList.map(rect => {
      const extra = (scale - 1) * rect.height;
      return {
        left: rect.left,
        top: rect.top - (extra / 2),
        width: rect.width,
        height: Math.max(1, rect.height + extra),
      };
    });

    return Overlayer.highlight(adjustedRects, { color });
  }

  #renderReadaloudHighlight(sectionIndex, el, doc) {
    const range = doc.createRange();
    range.selectNodeContents(el);

    const overlayer = this.#getReadaloudOverlayer(sectionIndex, doc);
    const writingMode = doc.defaultView?.getComputedStyle(doc.body)?.writingMode;

    const elementChanged = this.#lastSpanHighlightedElement !== el;
    const colorChanged = this.#lastSpanHighlightedColor !== this.#highlightColor;
    const isUnderline = this.#readaloudHighlightMode === "underline";

    if (this.#readaloudHighlightMode === "text") {
      overlayer.element.style.opacity = "0";
      overlayer.element.style.zIndex = "0";
      overlayer.add(
        "readaloud",
        range,
        (rects, options) => this.#drawReadaloudHighlight(rects, options),
        {
          color: this.#highlightColor,
          thickness: this.#highlightThickness,
          underline: false,
          writingMode,
        },
      );
      if (elementChanged || colorChanged) {
        this.#readaloudSpanHighlighter.remove("readaloud");
        this.#readaloudSpanHighlighter.add("readaloud", range.cloneRange(), this.#highlightColor);
        this.#lastSpanHighlightedElement = el;
        this.#lastSpanHighlightedColor = this.#highlightColor;
      }
    } else {
      if (this.#lastSpanHighlightedElement) {
        this.#readaloudSpanHighlighter.remove("readaloud");
        this.#lastSpanHighlightedElement = null;
      }
      overlayer.element.style.opacity = "1";
      overlayer.element.style.zIndex = "0";
      overlayer.element.style.setProperty("--overlayer-highlight-opacity", "1");
      overlayer.element.style.setProperty("--overlayer-highlight-blend-mode", "normal");
      overlayer.add(
        "readaloud",
        range,
        (rects, options) => this.#drawReadaloudHighlight(rects, options),
        {
          color: this.#highlightColor,
          thickness: this.#highlightThickness,
          underline: isUnderline,
          writingMode,
        },
      );
    }
  }

  #clearReadaloudHighlight() {
    for (const overlayer of this.#readaloudOverlayers.values()) {
      overlayer.remove("readaloud");
    }
    this.#readaloudSpanHighlighter.remove("readaloud");
    this.#lastSpanHighlightedElement = null;
    this.#highlightedSectionIndex = null;
  }

  #refreshReadaloudHighlight() {
    const activeEl = this.#highlightedElement?.deref?.();
    if (!activeEl || this.#highlightedSectionIndex == null) return;
    const doc = activeEl.ownerDocument;
    if (!doc) return;
    this.#renderReadaloudHighlight(this.#highlightedSectionIndex, activeEl, doc);
  }

  highlightFragment(sectionIndex, textId, seekToLocation = false) {
    debugLog("FoliateManager", `highlightFragment(sectionIndex: ${sectionIndex}, textId: ${textId}, seekToLocation: ${seekToLocation})`);

    // Read-aloud / page-follow is driving the UI — never curl, and drop any
    // in-flight manual curl so narration navigation stays untouched.
    this.#pageTurnAnimator.setReadAloudActive(true);
    if (this.#spreadCurl.open) {
      this.#swipeCurlId = 0;
      this.#swipeCommitPending = false;
      this.#spreadCurl.cancel();
    }

    const prevHighlightEl = this.#highlightedElement?.deref?.();

    if (!this.#view?.book) {
      console.warn("[FM2] highlightFragment() called but book not loaded");
      return;
    }

    if (sectionIndex < 0 || sectionIndex >= (this.#view.book?.sections?.length ?? 0)) {
      console.warn("[FM2] highlightFragment: Invalid section index:", sectionIndex);
      return;
    }

    const renderer = this.#view?.renderer;
    if (!renderer) {
      console.warn("[FM2] highlightFragment: No renderer available");
      return;
    }

    const contents = renderer.getContents?.();
    const sectionHref = this.#view.book?.sections?.[sectionIndex]?.id;

    if (!contents || !contents.length) {
      debugLog("FoliateManager", "No contents loaded, storing pending highlight and navigating");
      this.#pendingHighlight = { sectionIndex, textId };
      if (sectionHref) this.#view.goTo(`${sectionHref}#${textId}`);
      return;
    }

    const content = contents.find(c => c.index === sectionIndex);
    if (!content?.doc) {
      debugLog("FoliateManager", `Section ${sectionIndex} not currently loaded, storing pending highlight and navigating`);
      this.#pendingHighlight = { sectionIndex, textId };
      if (sectionHref) this.#view.goTo(`${sectionHref}#${textId}`);
      return;
    }

    const doc = content.doc;
    const el = doc.getElementById(textId);
    if (!el) {
      debugLog("FoliateManager", `Element ${textId} not found yet in section ${sectionIndex}, storing as pending`);
      this.#pendingHighlight = { sectionIndex, textId };
      if (seekToLocation && sectionHref) this.#view.goTo(`${sectionHref}#${textId}`);
      return;
    }

    if (seekToLocation && sectionHref) {
      const pageInfo = this.#getElementPageInfo(el, doc, renderer);
      const intersectsCurrentPage = !renderer.scrolled && pageInfo?.visibleArea > 0;
      if (!intersectsCurrentPage) {
        debugLog("FoliateManager", `seekToLocation enabled, navigating to ${sectionHref}#${textId}`);
        this.#pendingHighlight = { sectionIndex, textId };
        this.#view.goTo(`${sectionHref}#${textId}`);
        return;
      }
      debugLog("FoliateManager", `Element ${textId} already intersects the current page; skipping anchor navigation`);
    }

    this.#pendingHighlight = null;

    const activeClass = this.#view?.book?.media?.activeClass || "epub-media-overlay-active";
    el.classList.add(activeClass);
    if (prevHighlightEl && prevHighlightEl !== el) {
      prevHighlightEl.classList.remove(activeClass);
    }
    this.#highlightedElement = new WeakRef(el);
    this.#highlightedSectionIndex = sectionIndex;
    this.#renderReadaloudHighlight(sectionIndex, el, doc);

    const playbackActiveClass = this.#view?.book?.media?.playbackActiveClass;
    if (playbackActiveClass) {
      doc.documentElement.classList.add(playbackActiveClass);
    }

    const splitInfo = this.#getElementSplitInfo(el, doc, renderer);
    const visibleRatio = splitInfo?.visibleRatio ?? 1.0;
    const offScreenRatio = splitInfo?.offScreenRatio ?? 0.0;

    debugLog("FoliateManager", `Element visibility: visible=${visibleRatio}, offScreen=${offScreenRatio}`);

    window.webkit?.messageHandlers?.ElementVisibility?.postMessage({
      textId: textId,
      visibleRatio: visibleRatio,
      offScreenRatio: offScreenRatio,
    });
  }

  clearHighlight() {
    const el = this.#highlightedElement?.deref?.();
    if (el) {
      const activeClass = this.#view?.book?.media?.activeClass || "epub-media-overlay-active";
      el.classList.remove(activeClass);
      const doc = el.ownerDocument;
      if (doc?.documentElement) {
        const playbackActiveClass = this.#view?.book?.media?.playbackActiveClass;
        if (playbackActiveClass) {
          doc.documentElement.classList.remove(playbackActiveClass);
        }
      }
    }
    this.#highlightedElement = null;
    this.#clearReadaloudHighlight();
    // Manual curl may run again on the next user gesture.
    this.#pageTurnAnimator.setReadAloudActive(false);
  }

  // MARK: - Search methods

  async startSearch(query, options = {}) {
    debugLog("FoliateManager", `startSearch(query: "${query}")`);

    if (!this.#view) {
      console.warn("[FM2] startSearch() called but view not initialized");
      window.webkit?.messageHandlers?.SearchError?.postMessage({
        message: "View not initialized"
      });
      return;
    }

    const searchOpts = {
      query,
      matchCase: options.matchCase ?? false,
      matchDiacritics: options.matchDiacritics ?? false,
      matchWholeWords: options.matchWholeWords ?? false,
    };

    try {
      for await (const result of this.#view.search(searchOpts)) {
        if (result === "done") {
          window.webkit?.messageHandlers?.SearchComplete?.postMessage({});
        } else if (result.progress !== undefined) {
          window.webkit?.messageHandlers?.SearchProgress?.postMessage({
            progress: result.progress
          });
        } else if (result.subitems) {
          window.webkit?.messageHandlers?.SearchResults?.postMessage({
            sectionLabel: result.label || "",
            results: result.subitems.map(item => ({
              cfi: item.cfi,
              pre: item.excerpt?.pre ?? "",
              match: item.excerpt?.match ?? "",
              post: item.excerpt?.post ?? "",
            }))
          });
        }
      }
    } catch (error) {
      console.error("[FM2] Search error:", error);
      window.webkit?.messageHandlers?.SearchError?.postMessage({
        message: error.message || "Search failed"
      });
    }
  }

  clearSearch() {
    debugLog("FoliateManager", "clearSearch()");
    if (!this.#view) {
      console.warn("[FM2] clearSearch() called but view not initialized");
      return;
    }
    this.#view.clearSearch();
  }

  async goToCFI(cfi) {
    debugLog("FoliateManager", `goToCFI(cfi: "${cfi}")`);
    if (!this.#view) {
      console.warn("[FM2] goToCFI() called but view not initialized");
      return;
    }
    await this.#view.goTo(cfi);
  }

  #getElementPageInfo(el, doc, renderer) {
    if (!el || !doc?.defaultView || !renderer) return null;

    const rects = Array.from(el.getClientRects())
      .filter(rect => rect.width > 0 && rect.height > 0);
    if (!rects.length) return null;

    const defaultView = doc.defaultView;
    const frameElement = defaultView.frameElement;
    const rendererRect = renderer.getBoundingClientRect?.();
    if (!frameElement || !rendererRect ||
        !rendererRect.width || !rendererRect.height) return null;

    const frameRect = frameElement.getBoundingClientRect();
    const viewportRect = {
      left: Math.max(rendererRect.left, frameRect.left),
      right: Math.min(rendererRect.right, frameRect.right),
      top: Math.max(rendererRect.top, frameRect.top),
      bottom: Math.min(rendererRect.bottom, frameRect.bottom)
    };
    if (viewportRect.left >= viewportRect.right ||
        viewportRect.top >= viewportRect.bottom) return null;

    const writingMode =
      defaultView.getComputedStyle(doc.body)?.writingMode ?? '';
    if (writingMode.startsWith('vertical')) return null;

    const rtl = renderer.getAttribute?.('dir') === 'rtl';

    let totalArea = 0;
    let visibleArea = 0;
    let leftHiddenArea = 0;
    let rightHiddenArea = 0;

    for (const rect of rects) {
      const area = rect.width * rect.height;
      if (!area) continue;
      totalArea += area;

      const globalLeft = frameRect.left + rect.left;
      const globalRight = frameRect.left + rect.right;
      const globalTop = frameRect.top + rect.top;
      const globalBottom = frameRect.top + rect.bottom;

      const overlapLeft = Math.max(globalLeft, viewportRect.left);
      const overlapRight = Math.min(globalRight, viewportRect.right);
      const overlapTop = Math.max(globalTop, viewportRect.top);
      const overlapBottom = Math.min(globalBottom, viewportRect.bottom);
      const overlapWidth = Math.max(0, overlapRight - overlapLeft);
      const overlapHeight = Math.max(0, overlapBottom - overlapTop);

      if (overlapWidth > 0 && overlapHeight > 0) {
        visibleArea += overlapWidth * overlapHeight;
      }

      const verticalOverlap = Math.max(0,
        Math.min(globalBottom, viewportRect.bottom) -
        Math.max(globalTop, viewportRect.top));
      if (verticalOverlap <= 0) continue;

      const leftHiddenWidth = Math.max(0, Math.min(rect.width,
        viewportRect.left - globalLeft));
      const rightHiddenWidth = Math.max(0, Math.min(rect.width,
        globalRight - viewportRect.right));

      leftHiddenArea += leftHiddenWidth * verticalOverlap;
      rightHiddenArea += rightHiddenWidth * verticalOverlap;
    }

    if (!totalArea) return null;

    return {
      totalArea,
      visibleArea,
      forwardArea: rtl ? leftHiddenArea : rightHiddenArea,
      backwardArea: rtl ? rightHiddenArea : leftHiddenArea
    };
  }

  #getElementSplitInfo(el, doc, renderer) {
    if (renderer?.scrolled) return null;

    const pageInfo = this.#getElementPageInfo(el, doc, renderer);
    if (!pageInfo?.visibleArea || !pageInfo.forwardArea) return null;

    // Ignore the part of an overlapping highlight which is behind the current page.
    // Only the visible and forward portions determine whether and when to turn forward.
    const remainingArea = pageInfo.visibleArea + pageInfo.forwardArea;
    const visibleRatio = pageInfo.visibleArea / remainingArea;
    const forwardRatio = pageInfo.forwardArea / remainingArea;

    if (visibleRatio >= 0.98) return null;
    if (forwardRatio < 0.1) return null;

    return {
      visibleRatio,
      offScreenRatio: forwardRatio
    };
  }

  // MARK: - User highlight rendering (delegated to BookmarkManager)

  renderHighlights(jsonString) {
    this.#bookmarkManager.renderHighlights(jsonString);
  }

  clearAllHighlights() {
    this.#bookmarkManager.clearAllHighlights();
  }

  removeHighlight(id) {
    this.#bookmarkManager.removeHighlight(id);
  }

  setHighlightPalette(jsonString) {
    this.#bookmarkManager.setSelectionPalette(jsonString);
  }

  setTranslateAvailable(value) {
    this.#bookmarkManager.setTranslateAvailable(value);
  }

  setDefaultHighlightColor(colorId) {
    this.#bookmarkManager.setDefaultColor(colorId);
  }
}

export default FoliateManager;
