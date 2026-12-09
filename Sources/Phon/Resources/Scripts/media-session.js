(() => {
    'use strict';

    if (location.origin !== 'https://music.youtube.com' || window.__ytmMediaSession) return;

    const session = navigator.mediaSession;
    const proto = typeof MediaSession !== 'undefined'
        ? MediaSession.prototype
        : (session ? Object.getPrototypeOf(session) : null);
    const nativeSetActionHandler = proto?.setActionHandler;
    if (!session || typeof nativeSetActionHandler !== 'function') return;

    const blockedActions = new Set(['seekbackward', 'seekforward']);
    const trackActions = {
        previoustrack: { command: 'prev', pageHandler: null },
        nexttrack: { command: 'next', pageHandler: null }
    };

    const invokeTrackAction = (action, details) => {
        const entry = trackActions[action];
        if (typeof entry.pageHandler === 'function') {
            return entry.pageHandler.call(session, details);
        }
        window.__ytmNative?.dispatch('command', { action: entry.command });
    };

    const boundTrackHandlers = {
        previoustrack: details => invokeTrackAction('previoustrack', details),
        nexttrack: details => invokeTrackAction('nexttrack', details)
    };

    const applySafeHandler = (target, action, handler) => {
        try {
            return nativeSetActionHandler.call(target, action, handler);
        } catch {
            return undefined;
        }
    };

    const enforce = (target = session) => {
        applySafeHandler(target, 'seekbackward', null);
        applySafeHandler(target, 'seekforward', null);
        applySafeHandler(target, 'previoustrack', boundTrackHandlers.previoustrack);
        applySafeHandler(target, 'nexttrack', boundTrackHandlers.nexttrack);
    };

    proto.setActionHandler = function setActionHandler(action, handler) {
        if (blockedActions.has(action)) {
            return nativeSetActionHandler.call(this, action, null);
        }
        if (Object.prototype.hasOwnProperty.call(trackActions, action)) {
            trackActions[action].pageHandler = typeof handler === 'function' ? handler : null;
            return nativeSetActionHandler.call(this, action, boundTrackHandlers[action]);
        }
        return nativeSetActionHandler.call(this, action, handler);
    };

    Object.defineProperty(window, '__ytmMediaSession', {
        value: Object.freeze({ enforce }),
        configurable: false,
        writable: false
    });

    enforce(session);
})();
