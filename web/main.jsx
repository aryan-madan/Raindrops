import React, { memo, useEffect, useLayoutEffect, useRef, useState } from 'react';
import { createRoot } from 'react-dom/client';
import { FileText, Image, Film, Music2, Download, Plus, LoaderCircle, MessageCircle, Paperclip, LayoutGrid, List, ArrowUp, SlidersHorizontal, X } from 'lucide-react';
import { GlassScene, GlassSurface, GlassButton, GlassSegmented, GlassSegmentedItem, GlassTabBar, GlassTab, GlassSearchField, GlassMenu, GlassMenuTrigger, GlassMenuPopup, GlassMenuItem, GlassMenuHeading, GlassMenuSeparator } from '@moerat/liquid-glass/react';
import './style.css';

const TYPES = { png: 'image/png', jpg: 'image/jpeg', jpeg: 'image/jpeg', gif: 'image/gif', webp: 'image/webp', heic: 'image/heic', mp4: 'video/mp4', m4v: 'video/mp4', mov: 'video/quicktime', mp3: 'audio/mpeg', m4a: 'audio/mp4', wav: 'audio/wav', aac: 'audio/aac', pdf: 'application/pdf' };
const extension = name => name.split('.').pop().toLowerCase();
const TEXT = ['txt', 'md', 'csv', 'json', 'log', 'swift', 'js', 'jsx', 'ts', 'css', 'html', 'xml', 'py', 'sh', 'yml', 'yaml'];

// Files need the session header, so fetch them and hand the page a local URL.
// The type comes from our own list: a shared file can never run as a web page here.
function useFile(path, token, type) {
  const [state, set] = useState({});
  useEffect(() => {
    let url; let gone = false; set({});
    if (!path) return undefined;
    fetch(path, { headers: { 'x-raindrops-session': token } })
      .then(response => { if (!response.ok) throw new Error(); return response.blob(); })
      .then(blob => { if (gone) return; const typed = new Blob([blob], { type }); url = URL.createObjectURL(typed); set({ url, blob: typed }); })
      .catch(() => { if (!gone) set({ failed: true }); });
    return () => { gone = true; if (url) URL.revokeObjectURL(url); };
  }, [path, token, type]);
  return state;
}

// Previews are fetched once, and only when they come near the screen.
const previews = new Map();
function preview(path, token, type) {
  if (!previews.has(path)) previews.set(path, fetch(path, { headers: { 'x-raindrops-session': token } })
    .then(response => { if (!response.ok) throw new Error(); return response.blob(); })
    .then(blob => URL.createObjectURL(new Blob([blob], { type })))
    .catch(error => { previews.delete(path); throw error; }));
  return previews.get(path);
}

function Thumb({ file, token, fallback, onLoad }) {
  const gif = extension(file.name) === 'gif';
  const path = `/api/files/${file.id}${gif ? '' : '/preview'}`;
  const spot = useRef(null);
  const [url, seturl] = useState(null);
  const [failed, fail] = useState(false);
  useEffect(() => {
    if (url || failed) return undefined;
    let gone = false;
    const watcher = new IntersectionObserver(entries => {
      if (!entries.some(entry => entry.isIntersecting)) return;
      watcher.disconnect();
      preview(path, token, gif ? 'image/gif' : 'image/png').then(value => !gone && seturl(value)).catch(() => !gone && fail(true));
    }, { rootMargin: '300px' });
    watcher.observe(spot.current);
    return () => { gone = true; watcher.disconnect(); };
  }, [path, token, url, failed]);
  if (failed) return fallback;
  if (!url) return <span ref={spot} className="thumb waiting"/>;
  return <img className="thumb" src={url} alt={file.name} decoding="async" onLoad={onLoad}/>;
}

// Long press, right click or double click opens Delete on your own messages.
function Holdable({ open, children }) {
  const timer = useRef(null); const held = useRef(false); const start = useRef([0, 0]);
  const cancel = () => clearTimeout(timer.current);
  useEffect(() => cancel, []);
  return <div className="hold"
    onPointerDown={event => { held.current = false; start.current = [event.clientX, event.clientY]; cancel(); timer.current = setTimeout(() => { held.current = true; open(); }, 450); }}
    onPointerMove={event => { if (Math.hypot(event.clientX - start.current[0], event.clientY - start.current[1]) > 10) cancel(); }}
    onPointerUp={cancel} onPointerCancel={cancel} onPointerLeave={cancel}
    onClickCapture={event => { if (held.current) { event.preventDefault(); event.stopPropagation(); held.current = false; } }}
    onContextMenu={event => { event.preventDefault(); cancel(); open(); }}
    onDoubleClick={open}>{children}</div>;
}

// Where the last tap landed, so a preview can grow out of it.
let tap = [window.innerWidth / 2, window.innerHeight / 2];
window.addEventListener('pointerdown', event => { tap = [event.clientX, event.clientY]; }, true);
const desktop = window.matchMedia('(min-width: 601px)');

function useDesktop() {
  const [wide, set] = useState(desktop.matches);
  useEffect(() => {
    const change = () => set(desktop.matches);
    desktop.addEventListener('change', change);
    return () => desktop.removeEventListener('change', change);
  }, []);
  return wide;
}

function Viewer({ file, token, close }) {
  const backdrop = useRef(null); const sheet = useRef(null); const origin = useRef(tap); const closing = useRef(false);
  const motion = reverse => {
    const box = sheet.current.getBoundingClientRect();
    const x = origin.current[0] - box.left - box.width / 2; const y = origin.current[1] - box.top - box.height / 2;
    const frames = [{ opacity: 0, transform: `translate(${x}px, ${y}px) scale(.15)` }, { opacity: 1, transform: 'none' }];
    const still = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    const timing = { duration: still ? 0 : reverse ? 200 : 320, easing: 'cubic-bezier(.22,1,.36,1)', fill: 'both', direction: reverse ? 'reverse' : 'normal' };
    backdrop.current.animate([{ backgroundColor: 'transparent' }, {}], timing);
    return sheet.current.animate(frames, timing);
  };
  const dismiss = () => {
    if (closing.current) return;
    closing.current = true;
    motion(true).finished.then(close, close);
  };
  useLayoutEffect(() => { motion(false); }, []);
  useEffect(() => {
    const escape = event => { if (event.key === 'Escape') dismiss(); };
    window.addEventListener('keydown', escape);
    return () => window.removeEventListener('keydown', escape);
  }, []);
  // On a desktop, outside means around the card. A phone has no margin, so the empty space counts.
  const outside = event => { if (event.target === backdrop.current || (!desktop.matches && event.target.classList.contains('stage'))) dismiss(); };
  const ext = extension(file.name);
  const type = TYPES[ext] || (TEXT.includes(ext) ? 'text/plain' : 'application/octet-stream');
  const original = useFile(`/api/files/${file.id}`, token, type);
  const still = useFile(`/api/files/${file.id}/preview`, token, 'image/png');
  const [text, setText] = useState('');
  const [broken, setBroken] = useState(false);
  useEffect(() => { if (original.blob && TEXT.includes(ext)) original.blob.slice(0, 200000).text().then(setText); }, [original.blob, ext]);

  const save = () => { const link = document.createElement('a'); link.href = original.url; link.download = file.name; link.click(); };
  const picture = still.url ? <img src={still.url} alt={file.name}/> : <p>{still.failed ? 'No preview for this file. You can still download it.' : 'Loading…'}</p>;
  let body = picture;
  if (original.url && !broken) {
    if (type.startsWith('image/')) body = <img src={original.url} alt={file.name} onError={() => setBroken(true)}/>;
    else if (type.startsWith('video/')) body = <video src={original.url} controls playsInline onError={() => setBroken(true)}/>;
    else if (type.startsWith('audio/')) body = <audio src={original.url} controls/>;
    else if (type === 'text/plain') body = <pre>{text}</pre>;
  }
  return <div ref={backdrop} className="viewer" role="dialog" aria-modal="true" aria-label={file.name} onClick={outside}><div ref={sheet} className="sheet">
    <div className="bar"><GlassButton className="round" radius="capsule" onClick={dismiss} aria-label="Close"><X size={20}/></GlassButton><strong>{file.name}</strong>
      <GlassButton className="round" radius="capsule" onClick={save} disabled={!original.url} aria-label="Download">{original.url || original.failed ? <Download size={20}/> : <LoaderCircle size={20} className="spin"/>}</GlassButton></div>
    <div className="stage">{body}{type === 'application/pdf' && original.url && <GlassButton className="open" radius="capsule" onClick={() => window.open(original.url, '_blank')}>Open all pages</GlassButton>}</div>
  </div></div>;
}

const iconFor = name => {
  const type = TYPES[extension(name)] || '';
  return type.startsWith('image/') ? Image : type.startsWith('video/') ? Film : type.startsWith('audio/') ? Music2 : FileText;
};
const kindOf = name => {
  const ext = extension(name); const type = TYPES[ext] || '';
  if (type.startsWith('image/') || ext === 'svg') return 'Images';
  if (type.startsWith('video/')) return 'Videos';
  if (type.startsWith('audio/')) return 'Audio';
  return [...TEXT, 'pdf', 'doc', 'docx', 'pages', 'key', 'ppt', 'pptx', 'xls', 'xlsx', 'numbers', 'rtf'].includes(ext) ? 'Documents' : 'Other';
};

// Like iMessage: up to three emoji on their own are shown large, without a bubble.
const EMOJI = /\p{Emoji_Presentation}|\p{Extended_Pictographic}\uFE0F|[#*0-9]\uFE0F\u20E3/u;
const emojiOnly = text => {
  if (!Intl.Segmenter || !text) return false;
  const parts = [...new Intl.Segmenter().segment(text.replace(/\s/g, ''))];
  return parts.length >= 1 && parts.length <= 3 && parts.every(part => EMOJI.test(part.segment));
};

const Row = memo(function Row({ message, file, token, mine, first, last, open, picked, owned, actions }) {
  const Icon = file && iconFor(file.name);
  const [sure, setsure] = useState(false);
  useEffect(() => { if (!picked) setsure(false); }, [picked]);
  return <div className={`row ${mine ? 'me' : 'them'} ${last ? 'last' : ''} ${message.fresh ? 'fresh' : ''}`}>
    {!mine && first && <small>{message.name}</small>}
    {picked && owned && <div className="actions" role="menu">
      <button className="delete" onClick={() => sure ? actions.remove(message) : setsure(true)}>{sure ? 'Confirm delete' : 'Delete'}</button>
      <button aria-label="Close" onClick={() => actions.choose(null)}><X size={16}/></button>
    </div>}
    <Holdable open={() => owned && actions.choose(message.id)}>
      {file ? <button className="attachment" onClick={() => actions.view(file)}><Thumb file={file} token={token} onLoad={actions.stick} fallback={<span className="bubble file"><Icon size={18}/><span>{file.name}<em>{format(file.bytes)}</em></span></span>}/></button> : <div className={emojiOnly(message.text) ? 'jumbo' : 'bubble'}>{message.text}</div>}
    </Holdable>
    {last && <time>{new Date(message.time).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' })}</time>}
  </div>;
});

const ACCENTS = { '1c2b4a': '#3d6bd6', '0f3d3e': '#0f8a7e', '3b0d2e': '#c2307a', '2f6bff': '#2f6bff', '6d5efc': '#6d5efc', 'ff5e7a': '#ff4d6d', 'ff9f45': '#e57f18', 'e8dcc8': '#8a6a45' };

const shape = 'M250.5 106C333.563 106 401.113 172.408 402.959 255.027H403V370.586H402.983C402.792 374.932 400.744 379.08 397.205 381.874C394.455 384.055 391.104 385.168 387.739 385.168C385.213 385.168 382.677 384.542 380.374 383.271C371.692 378.478 362.652 376.048 353.508 376.048C340.022 376.048 326.861 381.147 316.445 390.414C313.574 392.971 309.949 394.267 306.31 394.267C303.173 394.267 300.026 393.301 297.342 391.349C296.509 390.743 295.666 390.158 294.815 389.59C283.399 381.258 267.756 376.119 250.5 376.119C233.356 376.119 217.804 381.19 206.407 389.427C205.477 390.044 204.556 390.682 203.646 391.343C200.962 393.295 197.815 394.261 194.679 394.261C191.044 394.261 187.42 392.965 184.543 390.408C174.127 381.146 160.966 376.042 147.48 376.042C138.335 376.042 129.297 378.472 120.614 383.266C118.311 384.536 115.774 385.162 113.248 385.162C109.883 385.162 106.538 384.048 103.783 381.873C100.256 379.079 98.2102 374.931 98.0176 370.586H98V255.027H98.041C99.8871 172.408 167.437 106 250.5 106ZM198.651 206.748C195.923 202.514 190.137 202.506 187.4 206.735C176.598 223.429 161.146 254.384 161.146 269.158C161.147 286.814 175.427 301.126 193.036 301.126C210.645 301.126 224.925 286.814 224.925 269.158C224.925 254.41 209.371 223.383 198.651 206.748ZM312.947 206.748C310.219 202.514 304.433 202.506 301.696 206.735C290.894 223.429 275.442 254.384 275.442 269.158C275.443 286.814 289.723 301.126 307.332 301.126C324.941 301.126 339.221 286.814 339.221 269.158C339.221 254.41 323.667 223.383 312.947 206.748Z';

function PinField({ value, onChange }) {
  const boxes = useRef([]);
  const latest = useRef(value);
  latest.current = value;
  const commit = next => { latest.current = next; onChange(next); };
  const focus = index => boxes.current[Math.max(0, Math.min(index, 3))]?.focus();

  const type = (index, raw) => {
    let digits = raw.replace(/\D/g, '');
    if (value[index] && digits.length === 2) digits = digits.replace(value[index], '') || value[index];
    if (!digits) return;
    commit((value.slice(0, index) + digits + value.slice(index + digits.length)).slice(0, 4));
    focus(index + digits.length);
  };

  const erase = (index, event) => {
    if (event.key !== 'Backspace') return;
    event.preventDefault();
    const target = value[index] ? index : index - 1;
    if (target < 0) return;
    commit(value.slice(0, target) + value.slice(target + 1));
    focus(target);
  };

  return <div className="pin" role="group" aria-label="PIN">
    {[0, 1, 2, 3].map(index => <div key={index} className="pin-box">
      <input ref={node => { boxes.current[index] = node; }} aria-label={`PIN digit ${index + 1}`} inputMode="numeric" autoComplete="off"
        value={value[index] || ''}
        onChange={event => type(index, event.target.value)}
        onKeyDown={event => erase(index, event)}
        onFocus={event => { if (index > latest.current.length) focus(latest.current.length); else event.target.select(); }}/>
    </div>)}
  </div>;
}

// Android can shrink the page for the keyboard by itself, which is exact. Measuring it by hand left a gap.
const android = /Android/i.test(navigator.userAgent);
if (android) {
  const meta = document.querySelector('meta[name="viewport"]') || document.head.appendChild(Object.assign(document.createElement('meta'), { name: 'viewport', content: 'width=device-width, initial-scale=1' }));
  if (!meta.content.includes('interactive-widget')) meta.content += ', interactive-widget=resizes-content';
}

// Apple devices keep their system font. Everything else gets Inter.
if (/Mac|iPhone|iPad|iPod/.test(navigator.userAgent)) document.documentElement.classList.add('apple');

function App() {
  const [info, setinfo] = useState(null);
  const [token, settoken] = useState(localStorage.getItem('raindrops') || '');
  const [ask, setask] = useState('');
  const [gate, setgate] = useState('');
  const [name, setname] = useState(localStorage.getItem('name') || '');
  const end = useRef(null);
  const [pin, setpin] = useState('');
  const [text, edit] = useState('');
  const [messages, update] = useState([]);
  const [files, setfiles] = useState([]);
  const [query, find] = useState('');
  const [busy, setbusy] = useState(false);
  const [progress, setprogress] = useState(0);
  const [error, seterror] = useState('');
  const input = useRef(null);
  const pinned = useRef(true);
  const [staged, stage] = useState([]);
  const [viewing, view] = useState(null);
  const [me, setme] = useState({ id: '', own: [] });
  const [chosen, choose] = useState(null);
  const [limit, setlimit] = useState(80);
  const [page, pick] = useState('Chat');
  const wide = useDesktop();
  const [layout, setlayout] = useState(localStorage.getItem('layout') || 'list');
  useEffect(() => { localStorage.setItem('layout', layout); }, [layout]);
  const [typing, settyping] = useState(false);
  const [kind, setkind] = useState('All');
  const [order, setorder] = useState('Newest');
  const seen = useRef({ raw: '', ids: null, asked: 0, applied: 0 });
  const queue = useRef(Promise.resolve());
  const paste = useRef(() => {});
  const stick = () => { const box = end.current?.parentElement; if (box && pinned.current) box.scrollTop = box.scrollHeight; };
  const call = async (path, { plain, ...opts } = {}) => {
    const response = await fetch(path, {
      ...opts,
      headers: { ...(token ? { 'x-raindrops-session': token } : {}), ...(opts.headers || {}) },
    });
    if (!response.ok) {
      let reason = `Request failed (${response.status})`;
      try { const body = await response.json(); reason = body.reason || body.error || reason; } catch { }
      throw new Error(reason);
    }
    const raw = await response.text();
    if (plain) return raw;
    return raw ? JSON.parse(raw) : null;
  };

  useEffect(() => {
    const read = () => fetch('/api/info', { cache: 'no-store' }).then(response => response.json()).then(next => setinfo(old => JSON.stringify(old) === JSON.stringify(next) ? old : next)).catch(() => seterror('This space is unavailable. Ask the host to start Raindrops.'));
    read();
    const timer = setInterval(read, 5000);
    return () => clearInterval(timer);
  }, []);

  const title = info?.title || 'Raindrops';
  const [back, fore] = (info?.icon || '000000,ffffff').split(',');
  const logo = <GlassSurface as="span" radius="capsule" tint={`#${back}99`} className="avatar" style={{ color: `#${fore}` }}><svg viewBox="20 20 460 460"><path fill="currentColor" d={shape}/></svg></GlassSurface>;

  useEffect(() => {
    document.title = title;
    const link = document.querySelector('link[rel="icon"]') || document.head.appendChild(Object.assign(document.createElement('link'), { rel: 'icon' }));
    link.href = `data:image/svg+xml,${encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="20 20 460 460"><circle cx="250" cy="250" r="230" fill="#${back}"/><path fill="#${fore}" d="${shape}"/></svg>`)}`;
  }, [title, back, fore]);
  useEffect(() => { localStorage.setItem('name', name); }, [name]);
  useEffect(() => { stick(); }, [messages, token, page]);

  // The logo choice colors your messages. Everything else stays neutral.
  useEffect(() => {
    const color = ACCENTS[back];
    const root = document.documentElement.style;
    if (color) { root.setProperty('--bubble', color); root.setProperty('--on-bubble', '#fff'); }
    else { root.removeProperty('--bubble'); root.removeProperty('--on-bubble'); }
  }, [back]);

  // iOS doesn't shrink the page for the keyboard, so follow the visible area instead.
  useEffect(() => {
    const port = window.visualViewport;
    if (!port) return undefined;
    const fit = () => {
      if (android) { requestAnimationFrame(stick); return; }
      document.documentElement.style.setProperty('--vh', `${port.height}px`);
      document.documentElement.style.setProperty('--top', `${port.offsetTop}px`);
      requestAnimationFrame(stick);
    };
    // iOS can report a half-open keyboard and then stay quiet, so measure again as it settles.
    let timers = [];
    const settle = () => {
      timers.forEach(clearTimeout);
      timers = [0, 100, 250, 450, 800].map(delay => setTimeout(fit, delay));
    };
    fit();
    // Some phones close the keyboard but leave the input focused, so drop focus ourselves.
    let tallest = port.height; let keyboard = false;
    const watch = () => {
      tallest = Math.max(tallest, port.height);
      const open = tallest - port.height > 150;
      if (keyboard && !open && document.activeElement?.tagName === 'INPUT') document.activeElement.blur();
      keyboard = open;
    };
    port.addEventListener('resize', watch);
    port.addEventListener('resize', settle); port.addEventListener('scroll', fit);
    window.addEventListener('focusin', settle); window.addEventListener('focusout', settle);
    return () => {
      timers.forEach(clearTimeout);
      port.removeEventListener('resize', watch); port.removeEventListener('resize', settle); port.removeEventListener('scroll', fit);
      window.removeEventListener('focusin', settle); window.removeEventListener('focusout', settle);
    };
  }, []);

  const load = async () => {
    const turn = ++seen.current.asked;
    try {
      const raw = await call('/api/state', { plain: true });
      if (turn < seen.current.applied) return;
      seen.current.applied = turn;
      if (raw === seen.current.raw) return;
      seen.current.raw = raw;
      const data = JSON.parse(raw);
      const known = seen.current.ids;
      seen.current.ids = new Set((data.messages || []).map(item => item.id));
      update(current => {
        const old = new Map(current.map(item => [item.id, item]));
        return (data.messages || []).map(item => {
          const before = old.get(item.id);
          const next = { ...item, fresh: before ? before.fresh : Boolean(known && !known.has(item.id)) };
          return before && JSON.stringify(before) === JSON.stringify(next) ? before : next;
        });
      });
      setfiles(data.files || []);
      setme({ id: data.you, own: data.own || [] });
    } catch (issue) {
      seterror(issue.message);
      if (issue.message.includes('Join this')) { localStorage.removeItem('raindrops'); settoken(''); }
    }
  };

  // One poll at a time, and none while the page is hidden.
  useEffect(() => {
    if (!token) return undefined;
    let gone = false; let timer;
    const poll = async () => {
      if (!document.hidden) await load();
      if (!gone) timer = setTimeout(poll, 1100);
    };
    seen.current.raw = '';
    poll();
    return () => { gone = true; clearTimeout(timer); };
  }, [token]);

  useEffect(() => {
    if (!ask) return undefined;
    const timer = setInterval(async () => {
      try {
        const result = await fetch(`/api/join/${ask}`).then(response => response.json());
        if (result.state === 'accepted' && result.token) {
          localStorage.setItem('raindrops', result.token);
          settoken(result.token);
          setask('');
          setgate('');
        } else if (result.state === 'declined' || result.state === 'missing') {
          seterror(result.reason || 'The host declined the request.');
          setask('');
        }
      } catch { }
    }, 1100);
    return () => clearInterval(timer);
  }, [ask]);

  const enter = async event => {
    event.preventDefault(); setbusy(true); seterror('');
    try {
      const result = await fetch('/api/join', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ name: name.trim() || 'Guest', pin: pin || null }) }).then(async response => {
        const body = await response.json();
        if (!response.ok) throw new Error(body.reason || 'Could not join.');
        return body;
      });
      if (result.state === 'accepted' && result.token) {
        localStorage.setItem('raindrops', result.token); settoken(result.token);
      } else if (result.state === 'pending') {
        setask(result.id); setgate('Waiting for the host to let you in…');
      } else seterror(result.reason || 'This space is unavailable.');
    } catch (issue) { seterror(issue.message); }
    finally { setbusy(false); }
  };

  const drops = Boolean(info?.drop);
  const shown = drops ? 'Attachments' : page;

  const attach = list => {
    if (drops) return;
    const picked = Array.from(list || []).map(file => ({ key: crypto.randomUUID?.() || `${Date.now()}-${Math.random()}`, file, url: file.type.startsWith('image/') ? URL.createObjectURL(file) : null }));
    if (!picked.length) return;
    stage(current => [...current, ...picked]); pick('Chat');
    if (input.current) input.current.value = '';
  };

  const drop = item => { if (item.url) URL.revokeObjectURL(item.url); stage(current => current.filter(other => other.key !== item.key)); };

  const upload = async file => {
    const record = await call('/api/files/start', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ name: file.name, bytes: file.size, kind: file.type || 'application/octet-stream', from: name.trim() || 'Guest' }) });
    const chunk = 2 * 1024 * 1024;
    for (let offset = 0; offset < file.size; offset += chunk) {
      await call(`/api/files/${record.id}/${offset}`, { method: 'PUT', headers: { 'content-type': 'application/octet-stream' }, body: file.slice(offset, offset + chunk) });
      setprogress(Math.round(Math.min(offset + chunk, file.size) / file.size * 100));
    }
  };

  // Sends queue up in order, so tapping quickly never drops or blocks a message.
  const send = event => {
    event?.preventDefault();
    let words = text.trim(); let waiting = staged;
    if (!words && !waiting.length) return;
    edit(''); stage([]); seterror(''); pinned.current = true;
    queue.current = queue.current.then(async () => {
      try {
        if (words) await call('/api/messages', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ text: words, name: name.trim() || 'Guest' }) });
        words = '';
        while (waiting.length) {
          setbusy(true); setprogress(0);
          await upload(waiting[0].file);
          if (waiting[0].url) URL.revokeObjectURL(waiting[0].url);
          waiting = waiting.slice(1);
        }
      } catch (issue) {
        seterror(issue.message);
        if (words) edit(current => current ? `${words}\n${current}` : words);
        stage(current => [...waiting, ...current]);
      } finally { setbusy(false); }
      await load();
    });
  };

  const act = async (path, opts) => {
    choose(null);
    try { await call(path, opts); await load(); }
    catch (issue) { seterror(issue.message); }
  };
  const actions = useRef({}).current;
  Object.assign(actions, {
    choose, view, stick,
    remove: message => act(`/api/messages/${message.id}`, { method: 'DELETE' }),
  });

  paste.current = event => {
    if (!token || drops || !event.clipboardData.files.length) return;
    event.preventDefault();
    attach(event.clipboardData.files);
  };
  useEffect(() => {
    const listen = event => paste.current(event);
    window.addEventListener('paste', listen);
    return () => window.removeEventListener('paste', listen);
  }, []);

  if (!token) return <div className="viewport"><GlassScene appearance="auto" className="scene"><main className="gate">
    <form className="card" onSubmit={enter}>
      {logo}<h1>{title}</h1>
      <p>{ask ? gate : 'Break the walled garden'}</p>
      {ask ? <LoaderCircle className="spin"/> : <>
        <GlassSearchField className="name-field" label="Your name" placeholder="Your name" value={name} onValueChange={value => setname(value.slice(0, 40))}/>
        {info?.pin && <PinField value={pin} onChange={setpin}/>}
        <GlassButton type="submit" radius="capsule" className="join" disabled={busy}>Join</GlassButton>
      </>}
    </form>
    {error && <GlassSurface radius="capsule" className="toast" role="status" onClick={() => seterror('')}>{error}</GlassSurface>}
  </main></GlassScene></div>;

  const visible = files.filter(file => (kind === 'All' || kindOf(file.name) === kind) && file.name.toLowerCase().includes(query.toLowerCase()));
  if (order === 'Newest') visible.reverse();
  if (order === 'Name') visible.sort((a, b) => a.name.localeCompare(b.name));
  if (order === 'Largest') visible.sort((a, b) => b.bytes - a.bytes);
  const byId = new Map(files.map(file => [file.id, file]));
  const own = new Set(me.own);
  const start = Math.max(0, messages.length - limit);

  return <div className="viewport"><GlassScene appearance="auto" className="scene"><main className="shell">
    <input ref={input} className="hidden" type="file" multiple onChange={event => attach(event.target.files)}/>
    <section className="chat" onPointerDown={event => { if (!event.target.closest('footer') && document.activeElement?.tagName === 'INPUT') document.activeElement.blur(); }} onDragOver={event => event.preventDefault()} onDrop={event => { event.preventDefault(); attach(event.dataTransfer.files); }}>
      <div className="fade" aria-hidden="true"><i/><i/><i/></div>
      <header>
        <div className="brand">{logo}<GlassSurface as="strong" radius="capsule" className="pill">{title}</GlassSurface></div>
        {wide && !drops && <GlassSegmented aria-label="View" className="switcher" value={page} onValueChange={pick}>
          <GlassSegmentedItem value="Chat">Chat</GlassSegmentedItem>
          <GlassSegmentedItem value="Attachments">Attachments</GlassSegmentedItem>
        </GlassSegmented>}
      </header>
      <div className={`pager ${shown === 'Chat' ? '' : 'second'}`}>
      <div className={`scroll ${staged.length && shown === 'Chat' ? 'staging' : ''}`} onScroll={event => { if (shown !== 'Chat') return; const box = event.currentTarget; pinned.current = box.scrollHeight - box.scrollTop - box.clientHeight < 80; }}>
        <>
          {start > 0 && <button className="earlier" onClick={() => { pinned.current = false; setlimit(value => value + 80); }}>Show earlier messages</button>}
          {messages.slice(start).map((message, offset) => {
            const index = start + offset;
            return <Row key={message.id} message={message} file={message.asset ? byId.get(message.asset) : undefined} token={token}
              mine={own.has(message.id)} first={messages[index - 1]?.name !== message.name} last={messages[index + 1]?.name !== message.name}
              picked={chosen === message.id} owned={own.has(message.id)} actions={actions}/>;
          })}
        </>
        <div ref={end}/>
      </div>
      <div className="scroll" aria-hidden={shown === 'Chat'}>
        <>
          <div className={layout === 'grid' ? 'grid' : 'list'}>
            {visible.map(file => { const Icon = iconFor(file.name); return layout === 'grid'
              ? <button key={file.id} className="tile" title={file.name} aria-label={file.name} onClick={() => view(file)}><Thumb file={file} token={token} fallback={<span className="blank"><Icon size={24}/><em>{file.name}</em></span>}/></button>
              : <button key={file.id} className="item" onClick={() => view(file)}><span className="square"><Thumb file={file} token={token} fallback={<Icon size={20}/>}/></span><span className="name">{file.name}<em>{format(file.bytes)}</em></span></button>; })}
          </div>
          {!visible.length && <p className="empty">{files.length ? 'Nothing matches. Try another filter.' : 'No attachments yet'}</p>}
        </>
      </div>
      </div>
      {error && <GlassSurface radius="capsule" className="toast" role="status" onClick={() => seterror('')}>{error}</GlassSurface>}
      <footer onFocus={event => { if (event.target.tagName === 'INPUT') settyping(true); }} onBlur={event => { if (event.target.tagName === 'INPUT') settyping(false); }}>
        <div className="line">
          {!drops && <GlassButton className="round" radius="capsule" aria-label="Attach file" onClick={() => input.current?.click()}>{busy ? `${progress}%` : <Plus/>}</GlassButton>}
          {shown === 'Chat' ? <GlassSurface radius={22} className={`composer ${staged.length ? 'holding' : ''}`}>
            {/* The input grows to hold whatever is attached to it. */}
            <div className="grow"><div>{staged.length > 0 && <div className="attached">{staged.map(item => <span key={item.key} className="staged">
              {item.url ? <img src={item.url} alt={item.file.name}/> : <span><FileText size={18}/>{item.file.name}</span>}
              <button type="button" aria-label={`Remove ${item.file.name}`} onClick={() => drop(item)}><X size={13}/></button>
            </span>)}</div>}</div></div>
            <form onSubmit={send}>
              <input aria-label="Message" autoComplete="off" placeholder="Type or paste a file" enterKeyHint="send" value={text} onChange={event => edit(event.target.value)}/>
              <button type="submit" className="go" aria-label="Send" disabled={!text.trim() && !staged.length} onPointerDown={event => event.preventDefault()}><ArrowUp size={18}/></button>
            </form>
          </GlassSurface> : <>
            <GlassSearchField className="search-field" label="Find a file" placeholder="Search" value={query} onValueChange={find}/>
            <GlassButton className="round" radius="capsule" aria-label={layout === 'grid' ? 'Show as list' : 'Show as grid'} onClick={() => setlayout(layout === 'grid' ? 'list' : 'grid')}>{layout === 'grid' ? <List size={18}/> : <LayoutGrid size={18}/>}</GlassButton>
            <GlassMenu>
              <GlassMenuTrigger className="round" radius="capsule" aria-label={`Filter: ${kind}, ${order}`}><SlidersHorizontal size={18}/></GlassMenuTrigger>
              <GlassMenuPopup side="top" align="end" width={200}>
                <GlassMenuHeading>Type</GlassMenuHeading>
                {['All', 'Images', 'Videos', 'Audio', 'Documents', 'Other'].map(value => <GlassMenuItem key={value} role="menuitemradio" checked={kind === value} onSelect={() => setkind(value)}>{value}</GlassMenuItem>)}
                <GlassMenuSeparator/>
                <GlassMenuHeading>Sort</GlassMenuHeading>
                {['Newest', 'Oldest', 'Name', 'Largest'].map(value => <GlassMenuItem key={value} role="menuitemradio" checked={order === value} onSelect={() => setorder(value)}>{value}</GlassMenuItem>)}
              </GlassMenuPopup>
            </GlassMenu>
          </>}
        </div>
        {!wide && !typing && !drops && <GlassTabBar aria-label="View" className="tabs" value={page} onValueChange={value => { settyping(false); pick(value); }}>
          <GlassTab value="Chat" icon={<MessageCircle size={22}/>} label="Chat"/>
          <GlassTab value="Attachments" icon={<Paperclip size={22}/>} label="Attachments"/>
        </GlassTabBar>}
      </footer>
    </section>
    {viewing && <Viewer key={viewing.id} file={viewing} token={token} close={() => view(null)}/>}
  </main></GlassScene></div>;
}
function format(bytes) {
  if (bytes < 1000) return `${bytes} B`;
  const units = ['KB', 'MB', 'GB', 'TB'];
  let value = bytes / 1000; let index = 0;
  while (value >= 1000 && index < units.length - 1) { value /= 1000; index += 1; }
  return `${value < 10 ? value.toFixed(1) : Math.round(value)} ${units[index]}`;
}
createRoot(document.getElementById('root')).render(<App/>);
