(() => {
    'use strict';

    if (location.origin !== 'https://music.youtube.com' || window.__ytmNative) return;

    const playerBarSelector = 'ytmusic-player-bar';
    const videoSelector = 'video.html5-main-video, video.video-stream, video';
    const promptSelector = 'ytmusic-you-there-renderer, tp-yt-paper-dialog';
    const playButton = '#play-pause-button, .play-pause-button';
    const mediaEvents = [
        'play', 'playing', 'pause', 'ended', 'loadedmetadata',
        'emptied', 'durationchange', 'seeked', 'timeupdate'
    ];
    let bar = null;
    let video = null;
    let lastPayload = '';
    let lastPlaying = false;
    let lastProgressReport = -Infinity;
    let lastTrackID = null;
    let updateQueued = false;
    let keepAliveEnabled = true;
    let interruption = null;
    let prompted = null;
    let fade = null;

    const post = (type, payload) => {
        window.webkit?.messageHandlers?.ytmBridge?.postMessage({ type, payload });
    };

    const text = element => element?.textContent?.trim() || '';
    const seconds = value => Number.isFinite(value) && value >= 0 ? value : 0;
    const isPlaying = () => Boolean(video && !video.paused && !video.ended);
    const safeID = value => typeof value === 'string' && /^[A-Za-z0-9_-]+$/.test(value);
    const likeButton = () => bar?.querySelector(
        'ytmusic-like-button-renderer #button-shape-like button, ' +
        'ytmusic-like-button-renderer #like-button button, ' +
        'ytmusic-like-button-renderer #like-button, ' +
        'ytmusic-like-button-renderer button[aria-pressed], ' +
        '#button-shape-like button'
    );

    function videoID() {
        const player = document.getElementById('movie_player');
        const playingID = player?.getVideoData?.()?.video_id;
        if (safeID(playingID)) return playingID;

        const trackLink = bar?.querySelector('.title[href]');
        const address = new URL(trackLink?.href || location.href, location.href);
        const fallback = address.pathname === '/watch' ? address.searchParams.get('v') : null;
        return video?.currentSrc && safeID(fallback) ? fallback : null;
    }

    function snapshot() {
        // Read MediaSession without replacing properties, handlers, or methods.
        const metadata = navigator.mediaSession?.metadata;
        const artwork = metadata?.artwork?.at(-1)?.src || bar?.querySelector('img')?.src;
        const byline = bar?.querySelector('.byline');
        const contributors = Array.from(byline?.querySelectorAll('a') || []);
        const album = contributors.find(link => /\/(browse\/MPRE|playlist)/.test(link.pathname));
        const renderer = bar?.querySelector('ytmusic-like-button-renderer');
        const liked = renderer?.getAttribute('like-status') === 'LIKE'
            || renderer?.likeStatus === 'LIKE'
            || likeButton()?.getAttribute('aria-pressed') === 'true';

        return {
            isPlaying: isPlaying(),
            title: metadata?.title || text(bar?.querySelector('.title')),
            artist: metadata?.artist || contributors.filter(link => link !== album).map(text).join(', ')
                || text(byline),
            album: metadata?.album || text(album),
            artworkURL: artwork?.startsWith('https://') ? artwork : null,
            videoId: videoID(),
            isLiked: liked,
            currentTime: seconds(video?.currentTime),
            duration: seconds(video?.duration)
        };
    }

    function report(progressOnly = false) {
        const now = performance.now();
        if (progressOnly && now - lastProgressReport < 500) return;
        const payload = snapshot();
        const serialized = JSON.stringify(payload);
        if (serialized === lastPayload) return;
        lastPayload = serialized;
        lastPlaying = payload.isPlaying;
        lastProgressReport = now;
        if (payload.videoId && payload.videoId !== lastTrackID) {
            lastTrackID = payload.videoId;
            window.__ytmNative.audio?.trackChanged(lastTrackID);
        }
        post('playbackState', payload);
    }

    function onMediaEvent(event) {
        if (event.type === 'play' || event.type === 'playing' || event.type === 'loadedmetadata') {
            window.__ytmMediaSession?.enforce?.();
        }
        if (event.type === 'play' || event.type === 'playing' || event.type === 'ended') {
            interruption = null;
        }
        if (event.type === 'ended') {
            const endedID = videoID();
            if (endedID) post('trackEnded', { videoId: endedID });
        }
        if (event.type === 'pause' && keepAliveEnabled && !video.ended &&
            lastPlaying && performance.now() >= explicitPauseUntil) {
            interruption = { video, id: videoID(), at: performance.now() };
        }
        report(event.type === 'timeupdate');
        if (event.type === 'pause') checkKeepAlive();
        // Metadata can change just after loadedmetadata or a playback transition.
        if (event.type !== 'timeupdate') queueUpdate();
    }

    function syncElements() {
        const currentBar = document.querySelector(playerBarSelector);
        if (currentBar !== bar) {
            barObserver.disconnect();
            bar = currentBar;
            if (bar) barObserver.observe(bar, {
                childList: true, subtree: true, characterData: true,
                attributes: true, attributeFilter: ['aria-pressed', 'like-status', 'src', 'href', 'title']
            });
        }

        const currentVideo = document.querySelector('video.html5-main-video, video.video-stream')
            || document.querySelector('video');
        if (currentVideo === video) return;
        for (const event of mediaEvents) video?.removeEventListener(event, onMediaEvent);
        video = currentVideo;
        interruption = null;
        for (const event of mediaEvents) video?.addEventListener(event, onMediaEvent);
    }

    function queueUpdate() {
        if (updateQueued) return;
        updateQueued = true;
        queueMicrotask(() => {
            updateQueued = false;
            syncElements();
            report();
            checkKeepAlive();
        });
    }

    const barObserver = new MutationObserver(queueUpdate);
    const relevant = [playerBarSelector, videoSelector, promptSelector].join(', ');
    const pageObserver = new MutationObserver(records => {
        for (const record of records) {
            if (record.type === 'attributes') {
                if (keepAliveEnabled && record.target.closest(promptSelector)) {
                    queueUpdate();
                    return;
                }
            } else if ((keepAliveEnabled && record.target.closest?.(promptSelector)) ||
                       [...record.addedNodes, ...record.removedNodes].some(node =>
                           node.nodeType === Node.ELEMENT_NODE &&
                           (node.matches(relevant) || node.querySelector(relevant)))) {
                queueUpdate();
                return;
            }
        }
    });

    let explicitPauseUntil = 0;

    function markExplicitPause() {
        explicitPauseUntil = performance.now() + 2500;
        interruption = null;
    }

    function visible(element) {
        return element?.getClientRects().length > 0 && !element.closest('[hidden], [aria-hidden="true"]')
            && getComputedStyle(element).visibility !== 'hidden';
    }

    function checkKeepAlive() {
        if (!keepAliveEnabled || sleepFading || !interruption) return;
        const { video: interruptedVideo, id, at } = interruption;
        if (video !== interruptedVideo || id !== videoID() || performance.now() - at > 2500) {
            interruption = null;
            return;
        }
        if (!video.paused) return;

        const dialogs = document.querySelectorAll(promptSelector);
        const prompt = [...dialogs].find(dialog => visible(dialog) &&
            (dialog.matches('ytmusic-you-there-renderer') ||
             dialog.querySelector('ytmusic-you-there-renderer') ||
             /(?:still (?:watching|listening)|video paused.*continue|仍在(?:观看|收听)|是否继续(?:观看|播放|收听)|继续(?:观看|收听)[吗嗎？?])/i
                 .test(text(dialog))));
        if (!prompt || prompt === prompted) return;
        const enabled = candidate => visible(candidate) && !candidate.disabled &&
            candidate.getAttribute('aria-disabled') !== 'true';
        const button = [...prompt.querySelectorAll('#confirm-button button, #confirm-button')].find(enabled)
            || [...prompt.querySelectorAll('yt-button-renderer button, yt-button-renderer')].find(candidate =>
                enabled(candidate) && !candidate.closest('#cancel-button, [dialog-dismiss]'));
        if (!button) return;

        const pauseMarker = explicitPauseUntil;
        prompted = prompt;
        interruption = null;
        button.click();
        setTimeout(() => {
            if (keepAliveEnabled && !sleepFading && video === interruptedVideo && id === videoID() &&
                video.paused && !video.ended && pauseMarker === explicitPauseUntil &&
                !visible(prompt)) {
                video.play().catch(() => {});
            }
            prompted = null;
        }, 250);
    }

    function setKeepAlive(enabled) {
        keepAliveEnabled = Boolean(enabled);
        if (!keepAliveEnabled) interruption = null;
    }

    function setVolume(state, volume) {
        state.lastVolume = volume;
        state.video.volume = volume;
    }

    function restoreVolume(state) {
        if (state.video && Math.abs(state.video.volume - state.lastVolume) < 0.001) {
            setVolume(state, state.initialVolume);
        }
    }

    let sleepFading = false;

    function resetFallbackFade() {
        if (!fade) return;
        clearInterval(fade.timer);
        restoreVolume(fade);
        fade = null;
    }

    function fadeOut(durationSec, startLevel = 1) {
        if (fade || !Number.isFinite(durationSec) || durationSec < 0) return;
        const state = fade = { video: null, initialVolume: 0, lastVolume: 0, timer: null };
        const started = performance.now();
        const tick = () => {
            const progress = durationSec === 0 ? 1 :
                Math.min(1, (performance.now() - started) / (durationSec * 1000));
            if (state.video !== video) {
                restoreVolume(state);
                state.video = video;
                state.initialVolume = state.lastVolume = video?.volume ?? 0;
            } else if (video && Math.abs(video.volume - state.lastVolume) >= 0.001) {
                state.initialVolume = video.volume;
            }
            if (video) setVolume(state, state.initialVolume * startLevel * (1 - progress));
            if (progress >= 1) clearInterval(state.timer);
        };
        if (durationSec > 0) state.timer = setInterval(tick, 100);
        tick();
    }

    function sleepFade(action, duration) {
        const engine = window.__ytmNative.audio;
        if (action === 'reset' || action === 'expire') {
            if (action === 'expire') command('pauseImmediately');
            engine?.handleSleepFade('reset');
            resetFallbackFade();
            sleepFading = false;
        } else if (action === 'fadeOut' && Number.isFinite(duration) && duration > 0) {
            sleepFading = true;
            if (!engine?.handleSleepFade(action, duration)) fadeOut(duration);
        }
    }

    function focusSearch() {
        const search = document.querySelector('ytmusic-search-box');
        const input = () => search?.querySelector('input');
        if (visible(input())) {
            input().focus();
            return;
        }
        search?.querySelector('#search-icon, .search-icon, button')?.click();
        requestAnimationFrame(() => input()?.focus());
    }

    function command(action) {
        syncElements();
        const engine = window.__ytmNative.audio;
        const target = video;
        const pause = (perform, immediate = false) => {
            markExplicitPause();
            if (engine) engine.pause(target, perform, immediate);
            else perform();
        };
        switch (action) {
        case 'playPause': {
            const button = bar?.querySelector(playButton);
            if (isPlaying()) {
                pause(() => {
                    if (video === target && !target.paused && button?.isConnected) button.click();
                    else target?.pause();
                });
            } else if (button) button.click();
            else target?.play().catch(() => {});
            break;
        }
        case 'pause':
        case 'pauseImmediately':
            pause(() => target?.pause(), action === 'pauseImmediately');
            break;
        case 'next':
            bar?.querySelector('#next-button, .next-button')?.click();
            break;
        case 'prev':
            bar?.querySelector('#previous-button, .previous-button')?.click();
            break;
        case 'toggleLike':
            likeButton()?.click();
            break;
        case 'focusSearch':
            focusSearch();
            break;
        }
        queueUpdate();
    }

    window.__ytmNative = {
        post,
        currentVideo() {
            syncElements();
            return video;
        },
        startFallbackFade: fadeOut,
        resetFallbackFade,
        dispatch(type, payload = {}) {
            if (type === 'command') command(payload.action);
            else if (type === 'setKeepAlive') setKeepAlive(payload.enabled);
            else if (type === 'sleepFade') sleepFade(payload.action, payload.durationSec);
            else if (type === 'playlistRequest') return this.playlist?.handleRequest(payload);
            else this.audio?.dispatch(type, payload);
        }
    };

    document.addEventListener('click', event => {
        if (event.isTrusted && isPlaying() &&
            (event.target.closest?.(playButton) || event.target === video)) markExplicitPause();
    }, true);
    document.addEventListener('keydown', event => {
        if (event.isTrusted && isPlaying() && ['Space', 'KeyK', 'MediaPlayPause', 'MediaStop'].includes(event.code) &&
            !event.metaKey && !event.ctrlKey && !event.altKey &&
            !event.target.closest?.('input, textarea, select, button, [contenteditable="true"], [role="textbox"]')) {
            markExplicitPause();
        }
    }, true);
    document.addEventListener('yt-navigate-finish', queueUpdate);
    window.addEventListener('popstate', queueUpdate);
    pageObserver.observe(document.documentElement, {
        childList: true, subtree: true, attributes: true,
        attributeFilter: ['opened', 'hidden', 'aria-hidden']
    });

    // Recover a fresh snapshot if metadata changes without a media or player-bar event.
    setInterval(() => { if (video && !isPlaying()) report(); }, 1000);
    queueUpdate();
})();
