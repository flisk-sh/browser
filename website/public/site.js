// The shared bar puts itself first in the page. "Skip to content" has to stay the first Tab stop.
document.body.prepend(document.querySelector('.skip'));

// The copy buttons. The page reads fine without them.
(() => {
  if (!navigator.clipboard) return;
  for (const button of document.querySelectorAll('[data-copy]')) {
    button.hidden = false;
    button.addEventListener('click', async () => {
      try {
        await navigator.clipboard.writeText(button.parentElement.querySelector('code').textContent);
        button.textContent = 'Copied';
      } catch {
        button.textContent = 'Not copied';
      }
      setTimeout(() => { button.textContent = 'Copy'; }, 1600);
    });
  }
})();
