(() => {
  const canvas = document.getElementById('document');
  if (!canvas) return;

  function blocks(root) {
    // Mermaid blocks stay excluded even when rendering fails and the source is visible.
    return [...root.querySelectorAll('[data-text]')]
      .filter(block => !block.closest('[data-kind="mermaid"], [hidden]'));
  }

  // The same projection supplies the index and maps UTF-16 matches back to real DOM nodes.
  // Generated gutters and controls are outside data-text. Images and hard breaks separate
  // searchable runs so a query cannot match space that has no visible text.
  function project(block, keepPositions) {
    const runs = [];
    const preserveWhitespace = Boolean(block.closest('pre, .source-text'));
    let text = '';
    let pieces = [];
    let space;

    function finishRun() {
      if (text) runs.push({ text, pieces, block });
      text = '';
      pieces = [];
      space = undefined;
    }

    function append(value, node, offset) {
      if (keepPositions && node) {
        pieces.push({ start: text.length, end: text.length + value.length, node, offset });
      }
      text += value;
    }

    function visit(node) {
      if (node.nodeType === Node.TEXT_NODE) {
        if (preserveWhitespace) {
          append(node.data, node, 0);
          return;
        }
        for (const token of node.data.matchAll(/[ \t\r\n\f]+|[^ \t\r\n\f]+/g)) {
          if (/[ \t\r\n\f]/.test(token[0][0])) {
            if (text && !space) space = { node, offset: token.index };
          } else {
            if (space) append(' ', space.node, space.offset);
            space = undefined;
            append(token[0], node, token.index);
          }
        }
        return;
      }
      if (node.nodeType !== Node.ELEMENT_NODE || node.hidden) return;
      if (node.matches('br, [data-kind="image"]')) {
        finishRun();
        return;
      }
      for (const child of node.childNodes) visit(child);
    }

    visit(block);
    finishRun();
    return runs;
  }

  function firstMatchingIndex(pieces, predicate) {
    let lower = 0;
    let upper = pieces.length;
    while (lower < upper) {
      const middle = Math.floor((lower + upper) / 2);
      if (predicate(pieces[middle])) upper = middle;
      else lower = middle + 1;
    }
    return lower;
  }

  function rangeFor(projection, match) {
    const { pieces } = projection;
    const start = pieces[firstMatchingIndex(pieces, piece => piece.end > match.startUTF16)];
    const end = pieces[firstMatchingIndex(pieces, piece => piece.start >= match.endUTF16) - 1];
    if (!start || !end || start.start >= match.endUTF16 || end.end <= match.startUTF16) return null;
    const range = document.createRange();
    range.setStart(start.node, start.offset + Math.max(0, match.startUTF16 - start.start));
    range.setEnd(end.node, end.offset + Math.min(end.end - end.start, match.endUTF16 - end.start));
    return range;
  }

  window.indexReviewDocuments = documents => {
    const template = document.createElement('template');
    return documents.map(html => {
      template.innerHTML = html;
      return blocks(template.content).flatMap(block => project(block, false).map(run => run.text));
    });
  };

  const supportsHighlights = Boolean(window.Highlight && CSS.highlights);
  let sequence = 0;
  let canvasRuns;
  let paintedBlocks = new Set();
  let fallback = [];
  let overlay;
  let scheduled = false;

  function scrollContainer(range) {
    return range.startContainer.parentElement.closest('.table-scroll, .source-code');
  }

  function repaintFallback() {
    scheduled = false;
    if (!overlay) return;
    const boxes = document.createDocumentFragment();
    for (const { range, current } of fallback) {
      const clip = scrollContainer(range)?.getBoundingClientRect();
      for (const rect of range.getClientRects()) {
        const left = Math.max(rect.left, clip?.left ?? 0, 0);
        const right = Math.min(rect.right, clip?.right ?? innerWidth, innerWidth);
        const top = Math.max(rect.top, clip?.top ?? 0, 0);
        const bottom = Math.min(rect.bottom, clip?.bottom ?? innerHeight, innerHeight);
        if (left >= right || top >= bottom) continue;
        const box = document.createElement('span');
        box.classList.toggle('current', current);
        Object.assign(box.style, {
          left: left + 'px', top: top + 'px', width: (right - left) + 'px', height: (bottom - top) + 'px',
        });
        boxes.append(box);
      }
    }
    overlay.replaceChildren(boxes);
  }

  function scheduleFallback() {
    if (!fallback.length || scheduled) return;
    scheduled = true;
    requestAnimationFrame(repaintFallback);
  }

  if (!supportsHighlights) {
    window.addEventListener('scroll', scheduleFallback, true);
    window.addEventListener('resize', scheduleFallback);
    new ResizeObserver(scheduleFallback).observe(canvas);
  }

  function reveal(range) {
    let rect = range.getClientRects()[0];
    if (!rect) return;
    const container = scrollContainer(range);
    if (container) {
      const bounds = container.getBoundingClientRect();
      if (rect.left < bounds.left || rect.right > bounds.right) {
        container.scrollLeft += rect.left - bounds.left - 20;
        rect = range.getClientRects()[0];
      }
    }
    if (rect.top < 24 || rect.bottom > innerHeight - 24) {
      window.scrollBy(0, rect.top - innerHeight / 2);
    }
  }

  window.paintReviewSearch = (matches, active, jump, nextSequence) => {
    if (nextSequence <= sequence) return;
    sequence = nextSequence;
    if (matches.length && !canvasRuns) canvasRuns = blocks(canvas).flatMap(block => project(block, true));
    const ranges = matches.flatMap((match, index) => {
      const run = canvasRuns[match.block];
      if (!run) return [];
      const range = rangeFor(run, match);
      return range ? [{ range, block: run.block, current: index === active }] : [];
    });
    const current = ranges.find(item => item.current)?.range;
    if (supportsHighlights) {
      CSS.highlights.delete('review-search');
      CSS.highlights.delete('review-search-active');
      const others = new Highlight();
      for (const { range, current } of ranges) if (!current) others.add(range);
      if (others.size) {
        others.priority = 1;
        CSS.highlights.set('review-search', others);
      }
      if (current) {
        const highlight = new Highlight(current);
        highlight.priority = 2;
        CSS.highlights.set('review-search-active', highlight);
      }
      // WebKit can keep stale Custom Highlight pixels painted after delete/set until the
      // previously highlighted blocks receive a repaint-level style invalidation.
      for (const block of paintedBlocks) {
        block.dataset.searchRepaint = block.dataset.searchRepaint === '1' ? '0' : '1';
      }
      paintedBlocks = new Set(ranges.map(item => item.block));
    } else {
      fallback = ranges;
      if (ranges.length && !overlay) {
        overlay = document.createElement('div');
        overlay.className = 'search-overlay';
        overlay.setAttribute('aria-hidden', 'true');
        document.body.append(overlay);
      }
      repaintFallback();
    }
    if (jump && current) reveal(current);
  };
})();
