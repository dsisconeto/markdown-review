(() => {
  function highlight(text, language) {
    if (language && hljs.getLanguage(language)) {
      return hljs.highlight(text, { language, ignoreIllegals: true }).value;
    }
    if (!language && text.length < 25000) {
      return hljs.highlightAuto(text, [
        'swift', 'kotlin', 'typescript', 'javascript', 'python', 'csharp',
        'rust', 'go', 'java', 'bash', 'json', 'xml', 'sql', 'yaml'
      ]).value;
    }
    return null;
  }

  function paintLines(numbered, markup) {
    const template = document.createElement('template');
    template.innerHTML = markup;
    const fragments = numbered.map(() => document.createDocumentFragment());
    let line = 0;

    function append(node, classes) {
      if (node.nodeType === Node.TEXT_NODE) {
        const parts = node.textContent.split('\n');
        for (let index = 0; index < parts.length; index++) {
          if (index > 0) line++;
          if (!parts[index] || !fragments[line]) continue;
          if (classes.length) {
            const token = document.createElement('span');
            token.className = classes.join(' ');
            token.textContent = parts[index];
            fragments[line].append(token);
          } else {
            fragments[line].append(parts[index]);
          }
        }
        return;
      }
      const scopes = node.nodeName === 'SPAN' ? [...classes, ...node.classList] : classes;
      for (const child of node.childNodes) append(child, scopes);
    }

    append(template.content, []);
    if (line + 1 === numbered.length &&
        fragments.every((fragment, index) => fragment.textContent === numbered[index].textContent)) {
      numbered.forEach((element, index) => element.replaceChildren(fragments[index]));
    }
  }

  for (const code of document.querySelectorAll('code[data-syntax]')) {
    try {
      const numbered = [...code.querySelectorAll(':scope > .source-line > [data-text]')];
      const text = numbered.length ? numbered.map(element => element.textContent).join('\n') : code.textContent;
      const markup = highlight(text, code.dataset.syntax.trim().toLowerCase());
      if (markup === null) continue;
      if (numbered.length) paintLines(numbered, markup);
      else code.innerHTML = markup;
    } catch {
      // Keep the original text when a grammar cannot render a block.
    }
  }
})();
