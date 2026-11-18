'use strict';
const copyButton = document.querySelector('[data-copy-report]');
if (copyButton) {
  copyButton.addEventListener('click', async () => {
    const report = document.getElementById('report-template');
    const status = document.getElementById('copy-status');
    try {
      if (!navigator.clipboard || !window.isSecureContext) throw new Error('Clipboard unavailable');
      await navigator.clipboard.writeText(report.textContent.trim());
      status.textContent = 'Template copied. Fill it in and share it with your pilot organizer. Nothing was sent.';
    } catch {
      status.textContent = 'Copy is unavailable here. Select the template text below and copy it manually. Nothing was sent.';
    }
  });
}
