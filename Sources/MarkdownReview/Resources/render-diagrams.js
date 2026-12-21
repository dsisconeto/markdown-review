(async () => {
  async function renderImage(theme, name, text) {
    globalThis.mermaid.initialize({
      startOnLoad: false,
      securityLevel: 'strict',
      suppressErrorRendering: true,
      htmlLabels: false,
      theme,
    });
    const { svg } = await globalThis.mermaid.render(name, text);
    const markup = new DOMParser().parseFromString(svg, 'image/svg+xml').documentElement;
    if (markup.localName !== 'svg') throw new Error('Invalid SVG');

    const image = new Image();
    image.alt = markup.querySelector('title')?.textContent.trim() || 'Diagrama Mermaid';
    const { width, height } = markup.viewBox.baseVal;
    if (width > 0 && height > 0) {
      image.width = Math.ceil(width);
      image.height = Math.ceil(height);
    }
    image.src = 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(svg);
    await image.decode();
    return image;
  }

  const diagrams = document.querySelectorAll('[data-kind="mermaid"]');
  for (const [index, figure] of diagrams.entries()) {
    const source = figure.querySelector('[data-text]');
    const preview = figure.querySelector('[data-diagram]');
    const caption = figure.querySelector('figcaption');
    const name = `review-diagram-${index}`;

    try {
      const light = await renderImage('neutral', name + '-light', source.textContent);
      const dark = await renderImage('dark', name + '-dark', source.textContent);
      // A picture swaps the generated image without rerendering the page or touching text anchors.
      const picture = document.createElement('picture');
      const darkSource = document.createElement('source');
      darkSource.media = '(prefers-color-scheme: dark)';
      darkSource.srcset = dark.src;
      picture.append(darkSource, light);
      preview.replaceChildren(picture);
      preview.hidden = false;
      source.hidden = true;
    } catch {
      caption.hidden = false;
    }
  }
})();
