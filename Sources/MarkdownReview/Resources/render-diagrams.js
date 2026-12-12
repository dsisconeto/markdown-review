(async () => {
  globalThis.mermaid.initialize({
    startOnLoad: false,
    securityLevel: 'strict',
    suppressErrorRendering: true,
    htmlLabels: false,
    theme: 'neutral',
  });

  const diagrams = document.querySelectorAll('[data-kind="mermaid"]');
  for (const [index, figure] of diagrams.entries()) {
    const source = figure.querySelector('[data-text]');
    const preview = figure.querySelector('[data-diagram]');
    const caption = figure.querySelector('figcaption');
    try {
      const { svg } = await globalThis.mermaid.render(`review-diagram-${index}`, source.textContent);
      const markup = new DOMParser().parseFromString(svg, 'image/svg+xml').documentElement;
      if (markup.localName !== 'svg') throw new Error('Invalid SVG');

      // An image keeps the diagram read-only and its markup out of the review page.
      const image = new Image();
      image.alt = markup.querySelector('title')?.textContent.trim() || 'Diagrama Mermaid';
      const width = markup.viewBox.baseVal.width;
      if (width > 0) image.width = Math.ceil(width);
      image.src = 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(svg);
      await image.decode();
      preview.replaceChildren(image);
      preview.hidden = false;
      source.hidden = true;
    } catch {
      caption.hidden = false;
    }
  }
})();
