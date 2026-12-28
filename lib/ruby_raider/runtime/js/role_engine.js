(function () {
  'use strict';
  if (window.__raider && window.__raider.role) { return; }

  // Keep in step with Raider::ROLES in lib/ruby_raider/runtime/by_role.rb.
  var ROLES = ('alert alertdialog application article banner blockquote button caption cell checkbox code ' +
    'columnheader combobox complementary contentinfo definition deletion dialog directory document emphasis feed ' +
    'figure form generic grid gridcell group heading img insertion link list listbox listitem log main marquee math ' +
    'menu menubar menuitem menuitemcheckbox menuitemradio meter navigation none note option paragraph presentation ' +
    'progressbar radio radiogroup region row rowgroup rowheader scrollbar search searchbox separator slider ' +
    'spinbutton status strong subscript superscript switch tab table tablist tabpanel term textbox time timer ' +
    'toolbar tooltip tree treegrid treeitem').split(' ');

  var NAME_FROM_CONTENT = ('button link heading cell option tab menuitem treeitem row gridcell columnheader ' +
    'rowheader switch checkbox radio tooltip menuitemcheckbox menuitemradio').split(' ');

  // Implicit roles by tag; tags that need a decision are handled in implicitRole.
  var TAG_ROLES = {
    article: 'article', aside: 'complementary', button: 'button', datalist: 'listbox', details: 'group',
    dialog: 'dialog', fieldset: 'group', figure: 'figure', form: 'form', h1: 'heading', h2: 'heading',
    h3: 'heading', h4: 'heading', h5: 'heading', h6: 'heading', hr: 'separator', main: 'main', math: 'math',
    menu: 'list', ol: 'list', ul: 'list', meter: 'meter', nav: 'navigation', option: 'option', output: 'status',
    progress: 'progressbar', table: 'table', tbody: 'rowgroup', thead: 'rowgroup', tfoot: 'rowgroup',
    td: 'cell', textarea: 'textbox', tr: 'row', div: 'generic', span: 'generic', p: 'paragraph',
    blockquote: 'blockquote', code: 'code', em: 'emphasis', strong: 'strong', del: 'deletion', ins: 'insertion',
    sub: 'subscript', sup: 'superscript', time: 'time', dfn: 'term', dt: 'term', dd: 'definition',
    caption: 'caption', html: 'document', search: 'search', address: 'group', optgroup: 'group'
  };

  var PLACEHOLDER_TYPES = ['text', 'search', 'url', 'tel', 'email', 'password', 'number'];

  var INPUT_ROLES = {
    button: 'button', image: 'button', reset: 'button', submit: 'button', checkbox: 'checkbox', radio: 'radio',
    range: 'slider', number: 'spinbutton', search: 'searchbox', email: 'textbox', tel: 'textbox',
    text: 'textbox', url: 'textbox', password: 'textbox'
  };

  var LIST_INPUTS = ['search', 'email', 'tel', 'text', 'url'];

  // A label or aria-labelledby id resolves in the element's own tree, so shadow roots work.
  function byId(el, id) {
    var root = el.getRootNode();
    return root && root.getElementById ? root.getElementById(id) : el.ownerDocument.getElementById(id);
  }

  // The parent on the page as shown: the slot an element is shown in, or the host of its shadow root.
  function shownParent(el) {
    if (el.assignedSlot) { return el.assignedSlot; }
    return el.parentElement || (el.parentNode && el.parentNode.host) || null;
  }

  // The child nodes as shown: an open shadow root replaces its host's children, a slot shows what was put in it.
  function shownChildren(el) {
    if (el.shadowRoot) { return el.shadowRoot.childNodes; }
    var slotted = el.localName === 'slot' && el.assignedNodes ? el.assignedNodes() : [];
    return slotted.length ? slotted : el.childNodes;
  }

  // Every element under root in the order shown. What the page doesn't show (children no slot takes, a slot's
  // unused fallback) comes after, for include_hidden.
  function allElements(root, out) {
    var shown = shownChildren(root);
    collect(shown, out);
    if (shown !== root.childNodes) {
      collect([].filter.call(root.childNodes, function (n) { return !n.assignedSlot; }), out);
    }
    return out;
  }

  function collect(nodes, out) {
    for (var i = 0; i < nodes.length; i++) {
      if (nodes[i].nodeType === 1) {
        out.push(nodes[i]);
        allElements(nodes[i], out);
      }
    }
  }

  // The nearest element around el that is not just a slot.
  function container(el) {
    var n = shownParent(el);
    while (n && n.localName === 'slot') { n = shownParent(n); }
    return n;
  }

  function has(object, key) { return Object.prototype.hasOwnProperty.call(object, key); }

  function normalize(text) { return String(text).replace(/\s+/g, ' ').trim(); }

  function explicitRole(el) {
    var tokens = (el.getAttribute('role') || '').toLowerCase().split(/\s+/);
    for (var i = 0; i < tokens.length; i++) {
      if (ROLES.indexOf(tokens[i]) >= 0) { return tokens[i]; }
    }
    return null;
  }

  function insideGrid(el) {
    for (var n = shownParent(el); n; n = shownParent(n)) {
      var role = explicitRole(n);
      if (role === 'grid' || role === 'treegrid') { return true; }
    }
    return false;
  }

  function inputRole(el) {
    var type = el.type;
    if (type === 'hidden') { return null; }
    if (el.hasAttribute('list') && LIST_INPUTS.indexOf(type) >= 0) { return 'combobox'; }
    return has(INPUT_ROLES, type) ? INPUT_ROLES[type] : null;
  }

  var SECTIONING = ['article', 'aside', 'main', 'nav', 'section'];

  function headerRole(el, landmark) {
    for (var n = shownParent(el); n; n = shownParent(n)) {
      if (SECTIONING.indexOf(n.localName) >= 0) { return 'generic'; }
    }
    return landmark;
  }

  function hasDataCell(row) {
    for (var i = 0; i < row.cells.length; i++) {
      if (row.cells[i].localName === 'td') { return true; }
    }
    return false;
  }

  function thRole(el) {
    var scope = (el.getAttribute('scope') || '').toLowerCase();
    if (scope === 'row') { return 'rowheader'; }
    if (scope === 'col') { return 'columnheader'; }
    var row = el.parentElement;
    var first = row && row.localName === 'tr' && el.cellIndex === 0;
    return first && hasDataCell(row) && !el.closest('thead') ? 'rowheader' : 'columnheader';
  }

  function implicitRole(el) {
    var tag = el.localName;
    switch (tag) {
      case 'a': return el.hasAttribute('href') ? 'link' : 'generic';
      case 'area': return el.hasAttribute('href') ? 'link' : 'generic';
      case 'header': return headerRole(el, 'banner');
      case 'footer': return headerRole(el, 'contentinfo');
      case 'img': return el.getAttribute('alt') === '' ? 'presentation' : 'img';
      case 'input': return inputRole(el);
      case 'li': return container(el) && /^(ul|ol|menu)$/.test(container(el).localName) ? 'listitem' : 'generic';
      case 'section': return isLabelled(el) ? 'region' : 'generic';
      case 'select': return el.multiple || el.size > 1 ? 'listbox' : 'combobox';
      case 'td': return insideGrid(el) ? 'gridcell' : 'cell';
      case 'th': return thRole(el);
      case 'summary': return null;
      default: return has(TAG_ROLES, tag) ? TAG_ROLES[tag] : null;
    }
  }

  // Cheap and non-recursive: never computes a name, so getRole cannot re-enter nameOf.
  function isLabelled(el) {
    var label = el.getAttribute('aria-label');
    if (label && normalize(label)) { return true; }
    var ids = (el.getAttribute('aria-labelledby') || '').split(/\s+/);
    for (var i = 0; i < ids.length; i++) {
      var ref = ids[i] ? byId(el, ids[i]) : null;
      if (ref && (normalize(ref.textContent) || normalize(ref.getAttribute('aria-label') || ''))) { return true; }
    }
    return false;
  }

  function getRole(el) { return explicitRole(el) || implicitRole(el); }

  function hiddenSelf(el) {
    if (el.getAttribute('aria-hidden') === 'true') { return true; }
    if (el.localName === 'input' && el.type === 'hidden') { return true; }
    var style = window.getComputedStyle(el);
    return (style.display === 'none' && el.localName !== 'area') || style.visibility === 'hidden' || style.visibility === 'collapse';
  }

  // The element whose layout box decides visibility: options of a closed select and display: contents
  // elements have no box of their own.
  function boxOwner(el) {
    var n = el.localName === 'option' ? el.closest('select') || el : el;
    while (shownParent(n) && window.getComputedStyle(n).display === 'contents') { n = shownParent(n); }
    return n;
  }

  function isHidden(el) {
    var owner = boxOwner(el);
    if (el.localName !== 'area' && owner.checkVisibility && !owner.checkVisibility()) { return true; }
    for (var n = el; n; n = shownParent(n)) {
      if (n.getAttribute('aria-hidden') === 'true') { return true; }
      if (n.localName !== 'area' && window.getComputedStyle(n).display === 'none') { return true; }
    }
    return hiddenSelf(el);
  }

  function textOfIds(el, attribute) {
    var ids = (el.getAttribute(attribute) || '').split(/\s+/);
    var parts = [];
    for (var i = 0; i < ids.length; i++) {
      var ref = ids[i] ? byId(el, ids[i]) : null;
      if (ref) { parts.push(nameOf(ref, { inRef: true, content: true, ref: true })); }
    }
    return parts.join(' ');
  }

  function ariaName(el) {
    if (el.hasAttribute('aria-labelledby')) {
      var referenced = textOfIds(el, 'aria-labelledby');
      if (normalize(referenced)) { return referenced; }
    }
    var label = el.getAttribute('aria-label');
    return label && normalize(label) ? label : '';
  }

  function selectedText(select) {
    var out = [];
    for (var i = 0; i < select.selectedOptions.length; i++) { out.push(select.selectedOptions[i].textContent); }
    return out.join(' ');
  }

  function embeddedValue(el, role) {
    if (role === 'textbox') { return 'value' in el ? el.value : el.textContent; }
    if (role === 'combobox' || role === 'listbox') {
      if (el.localName === 'select') { return selectedText(el); }
      return 'value' in el ? el.value : '';
    }
    if (role === 'slider' || role === 'spinbutton') {
      return el.getAttribute('aria-valuetext') || el.getAttribute('aria-valuenow') || el.value || '';
    }
    return '';
  }

  function inlineDisplay(el) {
    var display = window.getComputedStyle(el).display;
    return display === 'contents' || display.indexOf('inline') === 0;
  }

  function childrenText(el, o) {
    var out = '';
    var nodes = shownChildren(el);
    for (var i = 0; i < nodes.length; i++) {
      var n = nodes[i];
      if (n.nodeType === 3) {
        out += n.data;
      } else if (n.nodeType === 1) {
        var text = nameOf(n, { inRef: o.inRef, content: true, skip: o.skip, ref: false });
        out += inlineDisplay(n) ? text : ' ' + text + ' ';
      }
    }
    return out;
  }

  function labelsText(el, o) {
    var out = [];
    var labels = el.labels || [];
    for (var i = 0; i < labels.length; i++) {
      out.push(childrenText(labels[i], { inRef: o.inRef, skip: el }));
    }
    return out.join(' ');
  }

  function childElement(el, tag) {
    for (var n = el.firstElementChild; n; n = n.nextElementSibling) {
      if (n.localName === tag) { return n; }
    }
    return null;
  }

  function nativeName(el, o) {
    var tag = el.localName;
    var type = tag === 'input' ? el.type : '';
    var text = '';
    if (type === 'button' || type === 'submit' || type === 'reset') { return el.value || ''; }
    if (tag === 'img' || tag === 'area' || type === 'image') {
      text = el.getAttribute('alt') || '';
    } else if (tag === 'table') {
      text = el.caption ? childrenText(el.caption, { inRef: o.inRef }) : '';
    } else if (tag === 'fieldset' || tag === 'figure') {
      var holder = childElement(el, tag === 'fieldset' ? 'legend' : 'figcaption');
      text = holder ? childrenText(holder, { inRef: o.inRef }) : '';
    } else if (el.labels) {
      text = labelsText(el, o);
    }
    return text;
  }

  // o.top: the element asked about; o.ref: named by aria-labelledby (hidden state ignored);
  // o.inRef: inside a labelledby walk (no second labelledby); o.content: walking a name-from-content subtree.
  var computing = [];

  function nameOf(el, o) {
    if (el === o.skip || computing.indexOf(el) >= 0) { return ''; }
    computing.push(el);
    try {
      return computeName(el, o);
    } finally {
      computing.pop();
    }
  }

  function computeName(el, o) {
    if (!o.ref && (o.top ? isHidden(el) : hiddenSelf(el))) { return ''; }
    var role = getRole(el);
    var text = o.inRef ? '' : ariaName(el);
    if (!o.inRef && normalize(text)) { return text; }
    var label = o.inRef ? el.getAttribute('aria-label') : '';
    if (label && normalize(label)) { return label; }
    if (!o.top && normalize(embeddedValue(el, role))) { return embeddedValue(el, role); }
    text = nativeName(el, o);
    if (normalize(text)) { return text; }
    if (o.content || o.top && NAME_FROM_CONTENT.indexOf(role) >= 0) {
      text = childrenText(el, o);
      if (normalize(text)) { return text; }
    }
    var title = el.getAttribute('title');
    return title && normalize(title) ? title : placeholderOf(el);
  }

  function placeholderOf(el) {
    var typed = el.localName === 'input' && PLACEHOLDER_TYPES.indexOf(el.type) >= 0;
    return typed || el.localName === 'textarea' ? el.getAttribute('placeholder') || '' : '';
  }

  function nameWithin(el, includeHidden) {
    return normalize(nameOf(el, { top: true, ref: includeHidden }));
  }

  function accessibleName(el) { return nameWithin(el, false); }

  function headingLevel(el) {
    var explicit = parseInt(el.getAttribute('aria-level'), 10);
    if (explicit >= 1) { return explicit; }
    var tagged = /^h([1-6])$/.exec(el.localName);
    return tagged ? Number(tagged[1]) : 2;
  }

  var NO_TEXT = ['script', 'style', 'noscript', 'template', 'textarea', 'title', 'desc', 'video', 'audio', 'canvas',
    'object', 'iframe'];

  // The text a person sees in el: hidden parts are left out unless asked for, a closed select counts as the
  // option it shows, and a button input as its caption. Values typed into fields are not text.
  function shownText(el, includeHidden) {
    if (el.localName === 'br') { return ' '; }
    if (NO_TEXT.indexOf(el.localName) >= 0) { return ''; }
    var style = window.getComputedStyle(el);
    var seen = includeHidden || style.visibility === 'visible';
    if (el.localName === 'input') { return seen && /^(button|submit|reset)$/.test(el.type) ? el.value : ''; }
    if (el.localName === 'select' && getRole(el) === 'combobox') { return seen ? selectedText(el) : ''; }
    var closed = el.localName === 'details' && !el.open && !includeHidden;
    var nodes = closed ? [childElement(el, 'summary')].filter(Boolean) : shownChildren(el);
    var out = '';
    for (var i = 0; i < nodes.length; i++) {
      var n = nodes[i];
      if (n.nodeType === 3) {
        out += seen ? n.data : '';
      } else if (n.nodeType === 1 && (includeHidden || !leftOut(n))) {
        var text = shownText(n, includeHidden);
        out += inlineDisplay(n) ? text : ' ' + text + ' ';
      }
    }
    return out;
  }

  // Hidden with everything in it. visibility: hidden is not, because a child can be visible again.
  function leftOut(el) {
    return el.getAttribute('aria-hidden') === 'true' || window.getComputedStyle(el).display === 'none';
  }

  function contains(text, part) { return normalize(text).toLowerCase().indexOf(normalize(part).toLowerCase()) >= 0; }

  // Whether el has the wanted element inside it: { css } or { role, options }.
  function holds(el, wanted, includeHidden) {
    if (wanted.role) {
      var options = includeHidden ? Object.assign({}, wanted.options, { includeHidden: true }) : wanted.options;
      return role(el, wanted.role, options).length > 0;
    }
    if (el.querySelector(wanted.css)) { return true; }
    return allElements(el, []).some(function (inner) { return inner.matches(wanted.css); });
  }

  // Throws on a css that is not valid, at any depth, so it fails at once and not only when a candidate gets that far.
  function checkCss(options) {
    var wanted = options && options.has;
    if (!wanted) { return; }
    if (wanted.css) { document.createDocumentFragment().querySelector(wanted.css); }
    checkCss(wanted.options);
  }

  function pick(found, index) {
    var el = found[index < 0 ? found.length + index : index];
    return el ? [el] : [];
  }

  function role(scope, wanted, options) {
    var root = scope || document;
    var opts = options || {};
    var given = function (key) { return opts[key] !== null && opts[key] !== undefined; };
    var roles = [].concat(wanted);
    var needle = given('name') ? normalize(opts.name) : '';
    checkCss(opts);
    var found = allElements(root, []).filter(function (el) {
      if (roles.indexOf(getRole(el)) < 0) { return false; }
      if (given('level') && headingLevel(el) !== opts.level) { return false; }
      if (!opts.includeHidden && isHidden(el)) { return false; }
      if (given('name')) {
        var name = nameWithin(el, opts.includeHidden === true);
        if (!(opts.exact ? name === needle : contains(name, needle))) { return false; }
      }
      if (given('hasText') && !contains(shownText(el, opts.includeHidden === true), opts.hasText)) { return false; }
      return !given('has') || holds(el, opts.has, opts.includeHidden === true);
    });
    return given('nth') ? pick(found, opts.nth) : found;
  }

  window.__raider = window.__raider || {};
  Object.assign(window.__raider, { role: role, getRole: getRole, accessibleName: accessibleName, isHidden: isHidden });
})();
