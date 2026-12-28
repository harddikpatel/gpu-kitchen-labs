// mask.js: run in the AWS console page (browser_evaluate) after each full page load, before recording.
// Hides the account menu and replaces account IDs, resource IDs and IPs in visible text,
// in the page and in its same-origin iframes (the EC2 tables render in iframes), also in later updates.
() => {
  const rules = [
    [/\b\d{4}-\d{4}-\d{4}\b/g, 'XXXX-XXXX-XXXX'],
    [/\b\d{12}\b/g, 'XXXXXXXXXXXX'],
    [/\b(i|sg|ami|vol|eni|subnet|vpc|rtb|igw|sir|sgr)-[0-9a-f]{8,17}\b/g, '$1-xxxxxxxx'],
    [/\b(\d{1,3}\.){3}\d{1,3}\b/g, 'x.x.x.x'],
    [/\bip-\d+-\d+-\d+-\d+\b/g, 'ip-x-x-x-x'],
    [/\bec2-\d+-\d+-\d+-\d+\b/g, 'ec2-x-x-x-x'],
  ];
  const fix = s => rules.reduce((t, [re, to]) => t.replace(re, to), s);
  const maskDoc = doc => {
    if (!doc || !doc.body || doc.__masked) return;
    doc.__masked = true;
    const walk = root => {
      const w = doc.createTreeWalker(root, NodeFilter.SHOW_TEXT);
      for (let n; (n = w.nextNode());) { const t = fix(n.nodeValue); if (t !== n.nodeValue) n.nodeValue = t; }
      root.querySelectorAll && root.querySelectorAll('input,textarea').forEach(i => { const t = fix(i.value); if (t !== i.value) i.value = t; });
      root.querySelectorAll && root.querySelectorAll('iframe').forEach(f => {
        try { f.addEventListener('load', () => maskDoc(f.contentDocument)); maskDoc(f.contentDocument); } catch (e) {}
      });
    };
    const css = doc.createElement('style');
    css.textContent = '[data-testid="awsc-nav-account-menu-button"],#nav-usernameMenu,[data-testid="awsc-copy-accountid"]{visibility:hidden!important}';
    doc.head && doc.head.appendChild(css);
    walk(doc.body);
    new MutationObserver(ms => ms.forEach(m => {
      if (m.type === 'characterData') { const t = fix(m.target.nodeValue); if (t !== m.target.nodeValue) m.target.nodeValue = t; }
      m.addedNodes.forEach(n => n.nodeType === 3 ? (n.nodeValue = fix(n.nodeValue)) : n.nodeType === 1 && walk(n));
    })).observe(doc.body, { subtree: true, childList: true, characterData: true });
  };
  maskDoc(document);
  const leaks = [];
  const check = doc => {
    try {
      if (/\bi-[0-9a-f]{17}\b|\b\d{12}\b/.test(doc.body.innerText)) leaks.push('leak');
      doc.querySelectorAll('iframe').forEach(f => { try { check(f.contentDocument); } catch (e) { leaks.push('cross-origin frame'); } });
    } catch (e) {}
  };
  check(document);
  return leaks.join(',') || 'clean';
}
