(() => {
    'use strict';

    if (location.origin !== 'https://music.youtube.com' || window.__ytmPrebuffer) return;
    if (typeof HTMLMediaElement === 'undefined') return;

    const proto = HTMLMediaElement.prototype;
    const nativePlay = proto.play;
    const nativePause = proto.pause;
    const pausedDesc = Object.getOwnPropertyDescriptor(proto, 'paused');
    const nativePaused = pausedDesc?.get;
    if (typeof nativePlay !== 'function' || typeof nativePause !== 'function' || typeof nativePaused !== 'function') {
        return;
    }

    const TARGET_BUFFER_SEC = 10.0;
    const MAX_HOLD_MS = 10000;
    const POLL_MS = 60;
    const START_WINDOW_SEC = 0.35;

    const states = new WeakMap();

    function getState(media) {
        let state = states.get(media);
        if (!state) {
            state = {
                holding: false,
                suppressPause: false,
                suppressPlay: false,
                handledTrackKey: null,
                timer: null,
                poll: null,
                targetSec: TARGET_BUFFER_SEC
            };
            states.set(media, state);
        }
        return state;
    }

    function isMainPlayer(media) {
        if (!media || media.tagName !== 'VIDEO') return false;
        if (media.muted) return false;
        if (typeof media.matches === 'function') {
            return media.matches('video.html5-main-video, video.video-stream') || !media.className;
        }
        return true;
    }

    function currentTrackKey(media) {
        const player = document.getElementById('movie_player');
        const id = player?.getVideoData?.()?.video_id;
        return id || media.currentSrc || 'default';
    }

    function bufferedAhead(media) {
        const ranges = media.buffered;
        if (!ranges || ranges.length === 0) return 0;
        const now = Number.isFinite(media.currentTime) ? media.currentTime : 0;
        for (let i = 0; i < ranges.length; i++) {
            const start = ranges.start(i);
            const end = ranges.end(i);
            if (now >= start - 0.25 && now <= end + 0.05) {
                return Math.max(0, end - now);
            }
        }
        return 0;
    }

    function targetBufferFor(media) {
        const duration = media.duration;
        if (Number.isFinite(duration) && duration > 0) {
            return Math.min(TARGET_BUFFER_SEC, Math.max(1.5, duration - 0.5));
        }
        return TARGET_BUFFER_SEC;
    }

    function clearTimers(state) {
        if (state.timer !== null) {
            clearTimeout(state.timer);
            state.timer = null;
        }
        if (state.poll !== null) {
            clearInterval(state.poll);
            state.poll = null;
        }
    }

    function cancelHold(media, resetHandled = false) {
        const state = states.get(media);
        if (!state) return;
        clearTimers(state);
        state.holding = false;
        state.suppressPause = false;
        state.suppressPlay = false;
        if (resetHandled) {
            state.handledTrackKey = null;
        }
    }

    function releaseHold(media) {
        const state = states.get(media);
        if (!state || !state.holding) return;
        clearTimers(state);
        state.holding = false;
        state.suppressPause = false;
        if (!nativePaused.call(media)) return;
        state.suppressPlay = true;
        setTimeout(() => { state.suppressPlay = false; }, 200);
        try {
            const promise = nativePlay.call(media);
            if (promise && typeof promise.catch === 'function') {
                promise.catch(() => {
                    state.suppressPlay = false;
                });
            }
        } catch {
            state.suppressPlay = false;
        }
    }

    function checkBuffer(media) {
        const state = states.get(media);
        if (!state || !state.holding) return;
        const ahead = bufferedAhead(media);
        const duration = media.duration;
        const reachedEnd = Number.isFinite(duration) && duration > 0
            && (media.currentTime + ahead) >= duration - 0.35;
        if (ahead >= state.targetSec || reachedEnd) {
            releaseHold(media);
        }
    }

    function maybeBeginHold(media, event) {
        if (!isMainPlayer(media)) return;
        const state = getState(media);
        if (state.holding) {
            if (event.type === 'playing') event.stopImmediatePropagation();
            return;
        }
        if (nativePaused.call(media) || media.ended) return;

        const now = Number.isFinite(media.currentTime) ? media.currentTime : 0;
        if (now > START_WINDOW_SEC) return;

        const trackKey = currentTrackKey(media);
        if (state.handledTrackKey === trackKey) return;

        const ahead = bufferedAhead(media);
        const target = targetBufferFor(media);
        if (ahead <= 0 || ahead >= target) {
            if (ahead >= target) state.handledTrackKey = trackKey;
            return;
        }

        state.handledTrackKey = trackKey;
        state.targetSec = target;
        state.holding = true;
        state.suppressPause = true;
        if (event.type === 'playing') event.stopImmediatePropagation();

        try {
            nativePause.call(media);
        } catch {
            cancelHold(media, false);
            return;
        }

        state.timer = setTimeout(() => releaseHold(media), MAX_HOLD_MS);
        state.poll = setInterval(() => checkBuffer(media), POLL_MS);
    }

    if (pausedDesc.configurable) {
        Object.defineProperty(proto, 'paused', {
            configurable: true,
            enumerable: pausedDesc.enumerable ?? true,
            get() {
                const state = states.get(this);
                if (state?.holding) return false;
                return nativePaused.call(this);
            }
        });
    }

    proto.pause = function pause() {
        const state = states.get(this);
        if (state?.holding) {
            cancelHold(this, false);
            if (nativePaused.call(this)) {
                this.dispatchEvent(new Event('pause'));
                return;
            }
        }
        return nativePause.call(this);
    };

    proto.play = function play() {
        const state = states.get(this);
        if (state?.holding) {
            checkBuffer(this);
            return Promise.resolve();
        }
        return nativePlay.call(this);
    };

    const onEvent = event => {
        const media = event.target;
        if (!(media instanceof HTMLMediaElement)) return;
        const state = states.get(media);

        switch (event.type) {
        case 'pause':
            if (state?.suppressPause) {
                state.suppressPause = false;
                event.stopImmediatePropagation();
            }
            break;
        case 'play':
            if (state?.suppressPlay) {
                state.suppressPlay = false;
                event.stopImmediatePropagation();
            }
            break;
        case 'loadeddata':
        case 'canplay':
        case 'playing':
            maybeBeginHold(media, event);
            break;
        case 'progress':
        case 'canplaythrough':
            if (state?.holding) checkBuffer(media);
            break;
        case 'seeking':
            if (state?.holding) releaseHold(media);
            break;
        case 'emptied':
        case 'loadstart':
            cancelHold(media, true);
            break;
        }
    };

    for (const type of ['pause', 'play', 'loadeddata', 'canplay', 'playing',
                        'progress', 'canplaythrough', 'seeking', 'emptied', 'loadstart']) {
        document.addEventListener(type, onEvent, true);
    }

    Object.defineProperty(window, '__ytmPrebuffer', {
        value: Object.freeze({
            isHolding(media) { return Boolean(states.get(media)?.holding); },
            targetBufferSec: TARGET_BUFFER_SEC,
            maxHoldMs: MAX_HOLD_MS
        }),
        configurable: false,
        writable: false
    });
})();
