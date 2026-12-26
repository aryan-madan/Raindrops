let currentFiles = [];
let viewMode = localStorage.getItem('viewMode') || 'grid';
let uploadQueue = [];
let isUploading = false;
let isDraggingSeek = false;
let currentPath = "";
let permissions = { read: true, write: true };
let searchTerm = "";
let liveUpdates = false;

const IMAGE_EXTS = ['jpg', 'jpeg', 'png', 'gif', 'webp', 'svg'];
const VIDEO_EXTS = ['mp4', 'mov', 'webm'];
const AUDIO_EXTS = ['mp3', 'wav', 'ogg', 'm4a', 'flac', 'aac'];
const KIND_BY_EXT = {
    jpg: 'image', jpeg: 'image', png: 'image', gif: 'image', webp: 'image', svg: 'image',
    mp4: 'video', mov: 'video', webm: 'video',
    mp3: 'audio', wav: 'audio', ogg: 'audio', m4a: 'audio', flac: 'audio', aac: 'audio',
    pdf: 'pdf',
    zip: 'archive', rar: 'archive', '7z': 'archive', tar: 'archive', gz: 'archive',
    doc: 'doc', docx: 'doc', pages: 'doc', rtf: 'doc',
    xls: 'sheet', xlsx: 'sheet', csv: 'sheet', numbers: 'sheet',
    html: 'code', css: 'code', js: 'code', ts: 'code', py: 'code', swift: 'code', json: 'code',
    txt: 'text', md: 'text'
};
const ICON_BY_KIND = {
    folder: 'ph-folder',
    video: 'ph-film-strip',
    audio: 'ph-music-note',
    pdf: 'ph-file-pdf',
    archive: 'ph-archive',
    doc: 'ph-file-doc',
    sheet: 'ph-file-xls',
    code: 'ph-code',
    text: 'ph-file-text',
    image: 'ph-file-image',
    file: 'ph-file'
};

document.addEventListener('DOMContentLoaded', () => {
    checkPermissions();

    const events = new EventSource("/events");
    events.onmessage = () => checkPermissions();
    events.onopen = () => { liveUpdates = true; updateStatus(); };
    events.onerror = () => { liveUpdates = false; updateStatus(); };

    const chatLink = document.getElementById('chat-link');
    if (chatLink) {
        fetch('/chat', { cache: 'no-store' })
            .then(res => {
                if (!res.ok) return;
                const type = res.headers.get('content-type') || '';
                if (type.includes('text/html')) chatLink.hidden = false;
            })
            .catch(() => {});
    }

    const seek = document.getElementById('mp-seek');
    if (seek) {
        seek.addEventListener('mousedown', () => isDraggingSeek = true);
        seek.addEventListener('touchstart', () => isDraggingSeek = true);
        seek.addEventListener('mouseup', () => isDraggingSeek = false);
        seek.addEventListener('touchend', () => isDraggingSeek = false);
        updateSeekFill();
    }

    const container = document.getElementById('container');
    if (container) {
        container.addEventListener('click', e => {
            const item = e.target.closest('[data-name]');
            if (!item) return;
            if (item.dataset.type === 'folder') openFolder(item.dataset.name);
            else openFile(item.dataset.name);
        });
        container.addEventListener('keydown', e => {
            if (e.key !== 'Enter' && e.key !== ' ') return;
            const item = e.target.closest('[data-name]');
            if (!item || e.target !== item) return;
            e.preventDefault();
            if (item.dataset.type === 'folder') openFolder(item.dataset.name);
            else openFile(item.dataset.name);
        });
    }

    const breadcrumbs = document.getElementById('breadcrumbs');
    if (breadcrumbs) {
        breadcrumbs.addEventListener('click', e => {
            const crumb = e.target.closest('[data-path]');
            if (crumb) navigateTo(crumb.dataset.path);
        });
    }

    const fab = document.getElementById('fab-btn');
    if (fab) {
        fab.addEventListener('keydown', e => {
            if (e.key === 'Enter' || e.key === ' ') {
                e.preventDefault();
                toggleMenu('fab-menu', e);
            }
        });
    }

    document.addEventListener('keydown', e => {
        if (e.key === 'Escape') {
            const overlay = document.getElementById('preview-overlay');
            if (overlay && overlay.classList.contains('active')) closePreview();
            closeAllMenus();
            return;
        }
        const tag = document.activeElement ? document.activeElement.tagName : '';
        if (e.key === '/' && !/^(INPUT|TEXTAREA|SELECT)$/.test(tag) && permissions.read) {
            e.preventDefault();
            const search = document.getElementById('search');
            if (search) search.focus();
        }
    });
});

async function checkPermissions() {
    try {
        const res = await fetch('/permissions');
        if (res.ok) {
            permissions = await res.json();
        }
    } catch (e) {
        console.error("Failed to fetch permissions", e);
    }
    updateInterface();
}

function updateInterface() {
    updateStatus();

    // Write Permissions
    const uploadSection = document.getElementById('upload-section');
    const fabBtn = document.getElementById('fab-btn');
    const composeBar = document.getElementById('compose-bar');

    if (composeBar) composeBar.style.display = (permissions.read || permissions.write) ? '' : 'none';
    document.body.classList.toggle('read-off', !permissions.read);

    if (permissions.write) {
        if (uploadSection) uploadSection.style.display = '';
        if (fabBtn) fabBtn.style.display = '';
        setupDrag();
    } else {
        if (uploadSection) uploadSection.style.display = 'none';
        if (fabBtn) fabBtn.style.display = 'none';
        window.ondragover = null;
        window.ondrop = null;
    }

    // Read Permissions
    const searchWrap = document.querySelector('.search-wrap');
    const viewOpts = document.querySelector('.view-opts');
    const container = document.getElementById('container');
    const breadcrumbs = document.getElementById('breadcrumbs');

    if (permissions.read) {
        if (searchWrap) searchWrap.style.display = '';
        if (viewOpts) viewOpts.style.display = '';
        if (breadcrumbs) breadcrumbs.style.display = '';
        setView(viewMode);
        load();
    } else {
        if (searchWrap) searchWrap.style.display = 'none';
        if (viewOpts) viewOpts.style.display = 'none';
        if (breadcrumbs) breadcrumbs.style.display = 'none';
        currentFiles = [];
        searchTerm = '';
        updateHeader(0);

        if (container) {
            let msg = '';
            if (permissions.write) {
                msg = `
                <div class="empty">
                    <div class="empty-icon"><i class="ph-fill ph-cloud-arrow-up"></i></div>
                    <h3>Drop box mode</h3>
                    <p>You can upload files, but existing files are hidden.</p>
                </div>`;
            } else {
                msg = `
                <div class="empty">
                    <div class="empty-icon"><i class="ph-fill ph-lock-key"></i></div>
                    <h3>Clipboard only</h3>
                    <p>File transfer is currently disabled by the host.</p>
                </div>`;
            }
            container.className = viewMode;
            container.innerHTML = msg;
        }
    }
}

function updateStatus() {
    const dot = document.getElementById('status-dot');
    const title = document.getElementById('status-title');
    const sub = document.getElementById('status-sub');
    if (!dot || !title || !sub) return;

    let t = 'Full access';
    let s = 'Read and upload';
    if (permissions.read && !permissions.write) {
        t = 'Read only';
        s = 'Uploads are turned off';
    } else if (!permissions.read && permissions.write) {
        t = 'Drop box';
        s = 'Uploads only';
    } else if (!permissions.read && !permissions.write) {
        t = 'Locked';
        s = 'Disabled by host';
    } else if (!liveUpdates) {
        s = 'Reconnecting…';
    }
    title.textContent = t;
    sub.textContent = s;
    dot.classList.toggle('off', !liveUpdates);
}

function setView(mode) {
    if (!permissions.read) return;
    viewMode = mode;
    localStorage.setItem('viewMode', mode);
    const el = document.getElementById('container');
    if (el) el.className = mode;
    const btnGrid = document.getElementById('btn-grid');
    const btnList = document.getElementById('btn-list');
    if (btnGrid) btnGrid.className = `view-btn ${mode === 'grid' ? 'active' : ''}`;
    if (btnList) btnList.className = `view-btn ${mode === 'list' ? 'active' : ''}`;
    render(visibleFiles());
}

function visibleFiles() {
    if (!searchTerm) return currentFiles;
    return currentFiles.filter(item => item.name.toLowerCase().includes(searchTerm));
}

async function load() {
    if (!permissions.read) return;
    try {
        const res = await fetch(`/list?path=${encodeURIComponent(currentPath)}`);
        if (res.status === 403) {
            // Permissions might have changed mid-session
            permissions.read = false;
            updateInterface();
            return;
        }
        if (!res.ok) return;
        currentFiles = await res.json();
        render(visibleFiles());
        updateBreadcrumbs();
    } catch (e) {}
}

function escapeHtml(value) {
    return String(value)
        .replace(/&/g, '&amp;')
        .replace(/</g, '&lt;')
        .replace(/>/g, '&gt;')
        .replace(/"/g, '&quot;')
        .replace(/'/g, '&#39;');
}

function updateHeader(shownCount) {
    const title = document.getElementById('folder-title');
    const meta = document.getElementById('folder-meta');
    const count = document.getElementById('file-count');

    const folderName = currentPath ? currentPath.split('/').pop() : 'All Files';
    if (title) title.textContent = folderName;

    const total = currentFiles.length;
    if (meta) {
        if (!permissions.read) {
            if (permissions.write) meta.textContent = 'Drop box mode';
            else meta.textContent = 'Unavailable';
        } else if (searchTerm && typeof shownCount === 'number' && shownCount !== total) {
            meta.textContent = `${shownCount} of ${total} ${total === 1 ? 'item' : 'items'}`;
        } else if (total === 0) {
            meta.textContent = 'Empty folder';
        } else {
            meta.textContent = `${total} ${total === 1 ? 'item' : 'items'}`;
        }
    }
    if (count) count.textContent = permissions.read && !currentPath && total ? String(total) : '';
}

function updateBreadcrumbs() {
    if (!permissions.read) return;
    const el = document.getElementById('breadcrumbs');
    if (!el) return;

    let html = `<button class="crumb ${currentPath === '' ? 'active' : ''}" data-path=""><i class="ph-fill ph-house"></i>Home</button>`;

    if (currentPath) {
        const parts = currentPath.split('/');
        let buildPath = '';
        parts.forEach((p, i) => {
            buildPath += (buildPath ? '/' : '') + p;
            const isActive = i === parts.length - 1;
            html += `<i class="ph-bold ph-caret-right crumb-sep"></i>`;
            html += `<button class="crumb ${isActive ? 'active' : ''}" data-path="${escapeHtml(buildPath)}" title="${escapeHtml(buildPath)}">${escapeHtml(p)}</button>`;
        });

        const dlUrl = `/files/${encodeURIComponent(currentPath)}`;
        html += `<a href="${dlUrl}" class="btn-dl-folder" download><i class="ph-bold ph-download-simple"></i> Download folder</a>`;
    }

    el.innerHTML = html;
}

function navigateTo(path) {
    if (!permissions.read) return;
    currentPath = path;
    resetSearch();
    load();
    scrollToTop();
}

function resetSearch() {
    searchTerm = "";
    const search = document.getElementById('search');
    if (search) search.value = '';
}

function scrollToTop() {
    const area = document.getElementById('scroll-area');
    if (area) area.scrollTop = 0;
}

function kindFor(name, type) {
    if (type === 'folder') return 'folder';
    const ext = name.split('.').pop().toLowerCase();
    return KIND_BY_EXT[ext] || 'file';
}

function iconFor(kind) {
    return ICON_BY_KIND[kind] || 'ph-file';
}

function render(files) {
    if (!permissions.read) return;
    const el = document.getElementById('container');
    if (!el) return;

    updateHeader(files.length);

    if (!files.length) {
        if (searchTerm) {
            el.innerHTML = `
            <div class="empty">
                <div class="empty-icon"><i class="ph-fill ph-magnifying-glass"></i></div>
                <h3>No results</h3>
                <p>Nothing matches “${escapeHtml(searchTerm)}”.</p>
            </div>`;
        } else {
            el.innerHTML = `
            <div class="empty">
                <div class="empty-icon"><i class="ph-fill ph-cloud-arrow-up"></i></div>
                <h3>No files yet</h3>
                <p>${permissions.write ? 'Drop files here or use the upload button.' : 'Nothing has been shared to this folder.'}</p>
            </div>`;
        }
        return;
    }

    el.innerHTML = files.map(item => {
        const name = item.name;
        const type = item.type;
        const size = item.size;
        const ext = name.split('.').pop().toLowerCase();
        const kind = kindFor(name, type);
        const isImg = type === 'file' && IMAGE_EXTS.includes(ext);
        const fullRelPath = currentPath ? `${currentPath}/${name}` : name;
        const url = `/files/${encodeURIComponent(fullRelPath)}`;
        const icon = iconFor(kind);
        const meta = type === 'folder' ? 'Folder' : (size && size !== '--' ? size : ext.toUpperCase());
        const safeName = escapeHtml(name);

        if (viewMode === 'grid') {
            const preview = isImg
                ? `<img src="${url}" loading="lazy" alt="">`
                : `<i class="ph-fill ${icon}"></i>`;

            return `
            <div class="card" data-name="${safeName}" data-type="${type}" data-kind="${kind}" tabindex="0" role="button" title="${safeName}" aria-label="${safeName}">
                <div class="card-preview">${preview}</div>
                <div class="card-info">
                    <div class="name">${safeName}</div>
                    <div class="meta">${escapeHtml(meta)}</div>
                </div>
            </div>`;
        } else {
            const preview = isImg
                ? `<img src="${url}" loading="lazy" alt="">`
                : `<i class="ph-fill ${icon}"></i>`;

            return `
            <div class="row" data-name="${safeName}" data-type="${type}" data-kind="${kind}" tabindex="0" role="button" title="${safeName}" aria-label="${safeName}">
                <div class="row-icon">${preview}</div>
                <div class="row-body">
                    <div class="row-name">${safeName}</div>
                    <div class="row-size">${escapeHtml(meta)}</div>
                </div>
                <i class="ph-bold ph-caret-right row-chev"></i>
            </div>`;
        }
    }).join('');
}

function openFolder(name) {
    if (!permissions.read) return;
    currentPath = currentPath ? `${currentPath}/${name}` : name;
    resetSearch();
    load();
    scrollToTop();
}

function openFile(name) {
    if (!permissions.read) return;
    const ext = name.split('.').pop().toLowerCase();
    const fullRelPath = currentPath ? `${currentPath}/${name}` : name;
    const url = `/files/${encodeURIComponent(fullRelPath)}`;

    const isImg = IMAGE_EXTS.includes(ext);
    const isVid = VIDEO_EXTS.includes(ext);
    const isAudio = AUDIO_EXTS.includes(ext);

    if (isImg || isVid) {
        openPreview(name, url, isImg ? 'img' : 'video');
    } else if (isAudio) {
        openAudio(name, url);
    } else {
        const a = document.createElement('a');
        a.href = url;
        a.download = name;
        document.body.appendChild(a);
        a.click();
        document.body.removeChild(a);
    }
}

function openAudio(name, url) {
    const player = document.getElementById('mini-player');
    const audio = document.getElementById('audio-el');

    document.getElementById('mp-title').innerText = name;

    audio.dataset.downloadUrl = url;
    audio.dataset.downloadName = name;

    audio.src = url;
    const playPromise = audio.play();
    if (playPromise && playPromise.catch) playPromise.catch(() => {});

    player.classList.add('active');
    updatePlayIcon(true);
    updateSeekFill();
}

function downloadAudio() {
    const audio = document.getElementById('audio-el');
    const url = audio.dataset.downloadUrl || audio.src;
    const name = audio.dataset.downloadName || 'audio.mp3';

    if (url) {
        const a = document.createElement('a');
        a.href = url;
        a.download = name;
        document.body.appendChild(a);
        a.click();
        document.body.removeChild(a);
    }
}

function togglePlay() {
    const audio = document.getElementById('audio-el');
    if (audio.paused) {
        const playPromise = audio.play();
        if (playPromise && playPromise.catch) playPromise.catch(() => {});
        updatePlayIcon(true);
    } else {
        audio.pause();
        updatePlayIcon(false);
    }
}

function updatePlayIcon(isPlaying) {
    const icon = document.getElementById('mp-play-icon');
    if (icon) icon.className = isPlaying ? 'ph-fill ph-pause' : 'ph-fill ph-play';
}

function closeAudio() {
    const player = document.getElementById('mini-player');
    const audio = document.getElementById('audio-el');
    audio.pause();
    player.classList.remove('active');
}

function updateProgress() {
    if (isDraggingSeek) return;
    const audio = document.getElementById('audio-el');
    const seek = document.getElementById('mp-seek');
    const timeInfo = document.getElementById('mp-time');

    if (audio && audio.duration && isFinite(audio.duration) && seek) {
        seek.max = audio.duration;
        seek.value = audio.currentTime;
        timeInfo.innerText = formatTime(audio.currentTime) + ' / ' + formatTime(audio.duration);
        updateSeekFill();
    }
}

function seekAudio(val) {
    const audio = document.getElementById('audio-el');
    if (audio) audio.currentTime = val;
    updateSeekFill();
}

function updateSeekFill() {
    const seek = document.getElementById('mp-seek');
    if (!seek) return;

    const max = seek.max || 100;
    const val = seek.value || 0;
    const percent = (val / max) * 100;

    const fill = getComputedStyle(document.documentElement).getPropertyValue('--fg-primary').trim();
    const empty = getComputedStyle(document.documentElement).getPropertyValue('--bg-active').trim();

    const bg = `linear-gradient(to right, ${fill} 0%, ${fill} ${percent}%, ${empty} ${percent}%, ${empty} 100%)`;
    seek.style.background = bg;
}

function resetPlayer() {
    updatePlayIcon(false);
    const seek = document.getElementById('mp-seek');
    seek.value = 0;
    updateSeekFill();
    const audio = document.getElementById('audio-el');
    document.getElementById('mp-time').innerText = "0:00 / " + formatTime(audio ? audio.duration : 0);
}

function formatTime(seconds) {
    if (!seconds || !isFinite(seconds) || isNaN(seconds)) return "0:00";
    const m = Math.floor(seconds / 60);
    const s = Math.floor(seconds % 60);
    return `${m}:${s < 10 ? '0' : ''}${s}`;
}

function openPreview(name, url, type) {
    const overlay = document.getElementById('preview-overlay');
    const content = document.getElementById('preview-content');
    const title = document.getElementById('preview-title');
    const dl = document.getElementById('preview-dl');

    title.innerText = name;
    dl.href = url;
    dl.download = name;

    if (type === 'img') {
        content.innerHTML = `<img src="${url}" class="preview-media" alt="${escapeHtml(name)}">`;
    } else {
        content.innerHTML = `<video src="${url}" class="preview-media" controls autoplay playsinline></video>`;
    }

    requestAnimationFrame(() => {
        overlay.classList.add('active');
    });
}

function closePreview() {
    const overlay = document.getElementById('preview-overlay');
    overlay.classList.remove('active');
    setTimeout(() => {
        document.getElementById('preview-content').innerHTML = '';
    }, 300);
}

function toggleMenu(id, e) {
    if (e) e.stopPropagation();
    const el = document.getElementById(id);
    if (!el) return;
    const isActive = el.classList.contains('active');
    const fabBtn = document.getElementById('fab-btn');

    document.querySelectorAll('.dropdown-menu, .fab-menu').forEach(m => m.classList.remove('active'));
    if (fabBtn) fabBtn.classList.remove('active');

    if (!isActive) {
        el.classList.add('active');
        if (id === 'fab-menu' && fabBtn) fabBtn.classList.add('active');
    }
}

function closeAllMenus(e) {
    document.querySelectorAll('.dropdown-menu, .fab-menu').forEach(m => m.classList.remove('active'));
    const fabBtn = document.getElementById('fab-btn');
    if (fabBtn) fabBtn.classList.remove('active');
}

function triggerFile() {
    document.getElementById('file-input').click();
}

function triggerFolder() {
    document.getElementById('folder-input').click();
}

function handleFiles(files) {
    if (!permissions.write) {
        showToast("Uploads disabled");
        return;
    }
    Array.from(files).forEach(f => {
        let relPath = f.webkitRelativePath || f.name;
        if (currentPath) {
            relPath = currentPath + '/' + relPath;
        }
        uploadQueue.push({ file: f, path: relPath });
    });
    processNext();
}

async function processNext() {
    if (isUploading || !uploadQueue.length) return;
    isUploading = true;
    const item = uploadQueue.shift();

    showToast(`Uploading ${item.path}...`);
    try {
        const res = await fetch('/upload?name=' + encodeURIComponent(item.path), { method: 'POST', body: item.file });
        if (res.status === 403) {
            showToast('Upload forbidden');
        } else if (res.ok) {
            showToast('Uploaded');
        } else {
            showToast('Error uploading');
        }
    } catch (e) {
        showToast('Error uploading');
    }

    isUploading = false;
    if (uploadQueue.length) processNext();
    else {
        if (permissions.read) load();
        setTimeout(() => {
            const t = document.getElementById('toast');
            if (t) t.classList.remove('show');
        }, 2000);
    }
}

function showToast(msg) {
    const t = document.getElementById('toast');
    if (t) {
        t.innerText = msg;
        t.classList.add('show');
    }
}

function setupDrag() {
    const shade = document.getElementById('drag-shade');
    if (!shade) return;

    window.ondragover = e => {
        if (!permissions.write) return;
        e.preventDefault();
        shade.classList.add('active');
    };
    window.ondragleave = e => {
        if (!e.relatedTarget) shade.classList.remove('active');
    };
    window.ondrop = e => {
        if (!permissions.write) return;
        e.preventDefault();
        shade.classList.remove('active');
        handleFiles(e.dataTransfer.files);
    };
}

function filter() {
    searchTerm = (document.getElementById('search').value || '').trim().toLowerCase();
    render(visibleFiles());
}
