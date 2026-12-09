(() => {
    'use strict';

    const origin = 'https://music.youtube.com';
    const bridge = window.__ytmNative;
    if (location.origin !== origin || !bridge || bridge.playlist) return;

    const songsFilter = 'EgWKAQIIAWoMEAMQBBAJEAoQBRAV';
    const videoID = value => typeof value === 'string' && /^[\w-]{11}$/.test(value);
    const entryID = value => typeof value === 'string' && /^[\w=+/-]{1,200}$/.test(value);
    const playlistID = value => typeof value === 'string' && /^[\w-]{1,128}$/.test(value);
    const plainID = value => value.replace(/^VL/, '');
    const sleep = milliseconds => new Promise(resolve => setTimeout(resolve, milliseconds));
    const text = value => value?.runs?.map(run => run.text || '').join('').trim() || value?.simpleText?.trim() || '';
    const durations = /^\d+(?::\d{2}){1,2}$/;

    function fail(code) { throw new Error(code); }

    function config(name) {
        return window.ytcfg?.get?.(name) ?? window.ytcfg?.data_?.[name];
    }

    async function innerTube(signal) {
        const key = config('INNERTUBE_API_KEY');
        const context = config('INNERTUBE_CONTEXT');
        const cookies = new Map(document.cookie.split(/;\s*/).map(cookie => {
            const equals = cookie.indexOf('=');
            return [cookie.slice(0, equals), cookie.slice(equals + 1)];
        }));
        const sid = cookies.get('SAPISID') || cookies.get('__Secure-3PAPISID');
        if (!key || !context) fail('page_unavailable');
        if (config('LOGGED_IN') === false || !sid) fail('not_signed_in');
        const headers = { 'Content-Type': 'application/json', 'Origin': origin, 'X-Origin': origin };
        const now = Math.floor(Date.now() / 1000);
        const bytes = new TextEncoder().encode(`${now} ${sid} ${origin}`);
        const digest = await crypto.subtle.digest('SHA-1', bytes);
        const hex = Array.from(new Uint8Array(digest), byte => byte.toString(16).padStart(2, '0')).join('');
        headers.Authorization = `SAPISIDHASH ${now}_${hex}`;
        headers['X-Goog-AuthUser'] = String(config('SESSION_INDEX') ?? 0);
        headers['X-Youtube-Bootstrap-Logged-In'] = 'true';
        const pageID = config('DELEGATED_SESSION_ID');
        if (pageID) headers['X-Goog-PageId'] = pageID;
        const visitor = config('VISITOR_DATA') || context.client?.visitorData;
        const clientName = config('INNERTUBE_CONTEXT_CLIENT_NAME');
        const clientVersion = config('INNERTUBE_CONTEXT_CLIENT_VERSION') || context.client?.clientVersion;
        if (visitor) headers['X-Goog-Visitor-Id'] = visitor;
        if (clientName != null) headers['X-Youtube-Client-Name'] = String(clientName);
        if (clientVersion) headers['X-Youtube-Client-Version'] = clientVersion;

        return async (path, body, query = {}) => {
            const url = new URL('/youtubei/v1/' + path, origin);
            url.searchParams.set('key', key);
            url.searchParams.set('prettyPrint', 'false');
            for (const [name, value] of Object.entries(query)) url.searchParams.set(name, value);
            const response = await fetch(url, {
                method: 'POST', headers, credentials: 'include', signal, redirect: 'error',
                body: JSON.stringify({ context, ...body })
            });
            if (response.status === 401) fail('not_signed_in');
            if (response.status === 403) fail('permission_denied');
            if (response.status === 429) fail('rate_limited');
            if (!response.ok) fail('request_failed');
            const result = await response.json();
            if (!result || typeof result !== 'object' || result.error) fail('unexpected_response');
            return result;
        };
    }

    // Visit each visible renderer once. Menu and overlay renderers are handled separately.
    function collect(value, keys, output = [], skip = ['menu', 'overlay', 'responseContext']) {
        if (!value || typeof value !== 'object') return output;
        for (const [key, child] of Object.entries(value)) {
            if (keys.includes(key)) output.push([key, child]);
            else if (!skip.includes(key)) {
                collect(child, keys, output, skip);
            }
        }
        return output;
    }

    function thumbnail(renderer) {
        const sources = collect(renderer.thumbnail || renderer.thumbnailRenderer, ['thumbnails'])[0]?.[1];
        return sources?.filter(item => /^https:\/\//.test(item.url)).at(-1)?.url || null;
    }

    function trackRow(row, fromPlaylist) {
        const removeAction = fromPlaylist && collect(row.menu, ['playlistEditEndpoint'])
            .flatMap(([, action]) => action.actions || []).find(action => action.action === 'ACTION_REMOVE_VIDEO');
        const titleColumn = row.flexColumns?.[0]?.musicResponsiveListItemFlexColumnRenderer?.text;
        const endpoint = row.overlay?.musicItemThumbnailOverlayRenderer?.content
            ?.musicPlayButtonRenderer?.playNavigationEndpoint?.watchEndpoint
            || titleColumn?.runs?.[0]?.navigationEndpoint?.watchEndpoint
            || row.navigationEndpoint?.watchEndpoint;
        const id = endpoint?.videoId || row.playlistItemData?.videoId || removeAction?.removedVideoId;
        const layout = row.musicItemRendererDisplayPolicy;
        if (!videoID(id) || (!endpoint && !fromPlaylist)
            || (!fromPlaylist && ['MUSIC_ITEM_RENDERER_DISPLAY_POLICY_GREY_OUT',
                'MUSIC_ITEM_RENDERER_DISPLAY_POLICY_HIDDEN'].includes(layout))) {
            return null;
        }
        const title = text(titleColumn);
        if (!title) return null;

        const columns = row.flexColumns?.slice(1).map(column => column.musicResponsiveListItemFlexColumnRenderer?.text) || [];
        const runs = columns.flatMap(column => column?.runs || []);
        const browseType = run => run.navigationEndpoint?.browseEndpoint?.browseEndpointContextSupportedConfigs
            ?.browseEndpointContextMusicConfig?.pageType;
        const artistRuns = runs.filter(run => ['MUSIC_PAGE_TYPE_ARTIST', 'MUSIC_PAGE_TYPE_USER_CHANNEL'].includes(browseType(run)));
        const albumRun = runs.find(run => browseType(run) === 'MUSIC_PAGE_TYPE_ALBUM');
        const metadata = columns.map(text);
        const byline = (columns[0]?.runs || []).map(run => run.text || '').join('')
            .split(/\s+[•·]\s+/).map(part => part.trim());
        const category = endpoint?.watchEndpointMusicSupportedConfigs?.watchEndpointMusicConfig?.musicVideoType;
        const fixedDuration = row.fixedColumns?.map(column => text(column.musicResponsiveListItemFixedColumnRenderer?.text))
            .find(value => durations.test(value));
        const idInPlaylist = row.playlistItemData?.playlistSetVideoId || row.playlistItemData?.setVideoId
            || removeAction?.setVideoId;
        return {
            videoId: id,
            setVideoId: fromPlaylist && entryID(idInPlaylist) ? idInPlaylist : null,
            title,
            artist: artistRuns.map(run => run.text).join(', ')
                || (fromPlaylist || byline.length === 1 ? byline[0] : byline[1]) || '',
            album: albumRun?.text || (fromPlaylist ? metadata[1] : '') || '',
            durationText: fixedDuration || [...metadata, ...byline].find(value => durations.test(value)) || '',
            thumbnailURL: thumbnail(row),
            category
        };
    }

    function continuation(containers) {
        const modern = collect(containers, ['continuationItemRenderer']).map(([, item]) => {
            const endpoint = item.continuationEndpoint;
            return endpoint?.continuationCommand?.token || endpoint?.commandExecutorCommand?.commands
                ?.find(command => command.continuationCommand?.request === 'CONTINUATION_REQUEST_TYPE_BROWSE')
                ?.continuationCommand?.token;
        }).find(Boolean);
        if (modern) return { token: modern, legacy: false };
        const legacy = collect(containers, ['nextContinuationData']).map(([, item]) => item.continuation).find(Boolean);
        if (legacy) return { token: legacy, legacy: true };
    }

    async function browsePages(api, browseId, readPage) {
        let result = await api('browse', { browseId });
        const visited = new Set();
        for (let page = 0; page < 20; page++) {
            if (result.alerts?.some(alert => alert.alertRenderer?.type === 'ERROR')) fail('permission_denied');
            const cursor = readPage(result);
            if (!cursor) return;
            const { token, legacy } = cursor;
            if (visited.has(token) || page === 19) fail('unexpected_response');
            visited.add(token);
            result = legacy
                ? await api('browse', { browseId }, { ctoken: token, continuation: token })
                : await api('browse', { continuation: token });
        }
    }

    function editable(row, id) {
        return row.isEditable === true || collect(row.menu, [
            'playlistEditorEndpoint', 'playlistEditEndpoint', 'deletePlaylistEndpoint', 'musicEditablePlaylistDetailHeaderRenderer',
            'musicPlaylistEditHeaderRenderer', 'apiUrl'
        ]).some(([key, item]) => {
            if (key === 'apiUrl') return /\/playlist\/delete$/.test(item);
            if (key === 'playlistEditEndpoint' || key === 'playlistEditorEndpoint') {
                return playlistID(item.playlistId) && plainID(item.playlistId) === id;
            }
            return true;
        });
    }

    async function listPlaylists(api) {
        const playlists = new Map();
        await browsePages(api, 'FEmusic_liked_playlists', result => {
            for (const [, row] of collect(result, ['musicTwoRowItemRenderer', 'musicResponsiveListItemRenderer'])) {
                const id = row.title?.runs?.[0]?.navigationEndpoint?.browseEndpoint?.browseId
                    || row.navigationEndpoint?.browseEndpoint?.browseId
                    || row.flexColumns?.[0]?.musicResponsiveListItemFlexColumnRenderer?.text?.runs?.[0]
                        ?.navigationEndpoint?.browseEndpoint?.browseId || row.playlistId;
                if (!playlistID(id) || !editable(row, plainID(id))) continue;
                const title = text(row.title || row.flexColumns?.[0]?.musicResponsiveListItemFlexColumnRenderer?.text);
                if (!title) continue;
                const subtitle = row.subtitle || row.flexColumns?.[1]?.musicResponsiveListItemFlexColumnRenderer?.text;
                const trackCountText = text(subtitle).split(/\s+[•·]\s+/).filter(part => /\p{Nd}/u.test(part)).at(-1);
                playlists.set(plainID(id), {
                    id: plainID(id), title, trackCountText: trackCountText ?? null, thumbnailURL: thumbnail(row)
                });
            }
            return continuation(result);
        });
        return [...playlists.values()];
    }

    async function getTracks(api, { playlistId, limit = 150 }) {
        if (!playlistID(playlistId)) fail('invalid_request');
        const max = Number.isInteger(limit) ? Math.max(1, Math.min(500, limit)) : 150;
        const tracks = [];
        await browsePages(api, 'VL' + plainID(playlistId), result => {
            const shelves = collect(result, ['musicPlaylistShelfRenderer', 'musicPlaylistShelfContinuation']);
            const containers = shelves.length ? shelves : collect(result, [
                'appendContinuationItemsAction', 'reloadContinuationItemsCommand'
            ]);
            const rows = containers.flatMap(([, section]) => section.contents || section.continuationItems || []);
            for (const item of rows) {
                if (!item.musicResponsiveListItemRenderer) continue;
                const track = trackRow(item.musicResponsiveListItemRenderer, true);
                if (track) tracks.push(track);
                if (tracks.length === max) return;
            }
            return continuation(containers);
        });
        return tracks;
    }

    async function searchTrack(api, { query, limit = 5, preferOfficialAudio = true }) {
        if (typeof query !== 'string' || !query.trim() || query.length > 300) fail('invalid_request');
        const max = Number.isInteger(limit) ? Math.max(1, Math.min(15, limit)) : 5;
        const search = async filtered => {
            const result = await api('search', { query: query.trim(), ...(filtered && { params: songsFilter }) });
            const tracks = new Map();
            for (const [, row] of collect(result, ['musicResponsiveListItemRenderer'])) {
                const track = trackRow(row, false);
                if (track && (filtered || track.category || track.artist) && !tracks.has(track.videoId)) {
                    tracks.set(track.videoId, track);
                }
            }
            const matches = [...tracks.values()];
            if (preferOfficialAudio) {
                matches.sort((a, b) => Number(b.category === 'MUSIC_VIDEO_TYPE_ATV')
                    - Number(a.category === 'MUSIC_VIDEO_TYPE_ATV'));
            }
            return matches.slice(0, max);
        };
        const filtered = preferOfficialAudio ? await search(true) : [];
        return filtered.length ? filtered : search(false);
    }

    async function playTrack({ videoId, restart = false }) {
        if (!videoID(videoId)) fail('invalid_request');
        const watchURL = origin + '/watch?v=' + encodeURIComponent(videoId);
        const player = () => document.getElementById('movie_player');
        const current = () => player()?.getVideoData?.()?.video_id;
        const playing = () => current() === videoId && player()?.getPlayerState?.() === 1;
        const waitForPlayer = async () => {
            for (let attempt = 0; attempt < 12; attempt++) {
                if (playing() || (current() === videoId && player()?.getPlayerState?.() === 3)) return true;
                await sleep(100);
            }
            return false;
        };

        if (current() === videoId) {
            try {
                if (restart) {
                    if (typeof player()?.seekTo === 'function') {
                        player().seekTo(0, true);
                    } else {
                        const media = bridge.currentVideo?.();
                        if (media) media.currentTime = 0;
                    }
                }
                player()?.playVideo?.();
            } catch { /* Continue with navigation. */ }
            if (await waitForPlayer()) return {};
        }
        const app = document.querySelector('ytmusic-app');
        if (app) {
            app.dispatchEvent(new CustomEvent('yt-navigate', { bubbles: true, composed: true, detail: {
                endpoint: { watchEndpoint: { videoId } },
                url: '/watch?v=' + encodeURIComponent(videoId)
            } }));
            if (await waitForPlayer()) return {};
        }
        if (player()?.loadVideoById) {
            try {
                player().loadVideoById(restart ? { videoId, startSeconds: 0 } : videoId);
                if (await waitForPlayer()) return {};
            } catch { /* Reload the watch page if the active player cannot switch. */ }
        }
        // Reply before destroying the document so the native request can finish.
        setTimeout(() => location.assign(watchURL), 50);
        return {};
    }

    function editAction(action) {
        switch (action?.action) {
        case 'ACTION_ADD_VIDEO':
            if (videoID(action.addedVideoId)) return { action: action.action, addedVideoId: action.addedVideoId };
            break;
        case 'ACTION_REMOVE_VIDEO':
            if (videoID(action.removedVideoId) && entryID(action.setVideoId)) {
                return { action: action.action, removedVideoId: action.removedVideoId, setVideoId: action.setVideoId };
            }
            break;
        case 'ACTION_MOVE_VIDEO_BEFORE':
            if (entryID(action.setVideoId) && (action.movedSetVideoIdSuccessor == null
                || (entryID(action.movedSetVideoIdSuccessor) && action.movedSetVideoIdSuccessor !== action.setVideoId))) {
                return {
                    action: action.action, setVideoId: action.setVideoId,
                    ...(action.movedSetVideoIdSuccessor != null && {
                        movedSetVideoIdSuccessor: action.movedSetVideoIdSuccessor
                    })
                };
            }
            break;
        }
        fail('invalid_request');
    }

    async function applyMutations(api, { playlistId, actions }) {
        if (!playlistID(playlistId) || !Array.isArray(actions) || !actions.length || actions.length > 500) {
            fail('invalid_request');
        }
        const edits = actions.map(editAction);
        let appliedCount = 0;
        for (let offset = 0; offset < edits.length; offset += 15) {
            const chunk = edits.slice(offset, offset + 15);
            try {
                const result = await api('browse/edit_playlist', { playlistId: plainID(playlistId), actions: chunk });
                if (result.status !== 'STATUS_SUCCEEDED') fail('write_unconfirmed');
                appliedCount += chunk.length;
            } catch (error) {
                return { appliedCount, error: codeFor(error) };
            }
            if (appliedCount < edits.length) await sleep(250);
        }
        return { appliedCount };
    }

    async function createPlaylist(api, { title, description = '', videoIds }) {
        if (typeof title !== 'string' || !title.trim() || title.length > 150 ||
            typeof description !== 'string' || description.length > 5000 ||
            !Array.isArray(videoIds) || videoIds.length > 500 || !videoIds.every(videoID)) fail('invalid_request');
        const result = await api('playlist/create', { title: title.trim(), description, videoIds, privacyStatus: 'PRIVATE' });
        if (!playlistID(result.playlistId)) fail('write_unconfirmed');
        return { playlistId: plainID(result.playlistId) };
    }

    const errorCodes = new Set([
        'not_signed_in', 'permission_denied', 'rate_limited', 'request_failed', 'unexpected_response',
        'page_unavailable', 'invalid_request', 'write_unconfirmed', 'timed_out'
    ]);
    function codeFor(error) {
        if (error?.name === 'AbortError') return 'timed_out';
        return errorCodes.has(error?.message) ? error.message : 'request_failed';
    }

    const operations = { listPlaylists, getTracks, searchTrack, createPlaylist, applyMutations };
    bridge.playlist = {
        async handleRequest({ requestId, op, params = {} }) {
            const reply = (ok, data, error) => bridge.post('playlistResponse', { requestId, ok, data, error });
            const controller = new AbortController();
            const timeout = setTimeout(() => controller.abort(), 14000);
            try {
                let data;
                if (op === 'playTrack') {
                    data = await playTrack(params);
                } else {
                    if (op !== 'addTrack' && !Object.hasOwn(operations, op)) fail('invalid_request');
                    const api = await innerTube(controller.signal);
                    if (op === 'addTrack') {
                        const result = await applyMutations(api, { playlistId: params.playlistId, actions: [
                            { action: 'ACTION_ADD_VIDEO', addedVideoId: params.videoId }
                        ] });
                        if (result.error) fail(result.error);
                        data = result;
                    } else {
                        data = await operations[op](api, params);
                    }
                }
                reply(true, data, null);
            } catch (error) {
                reply(false, null, codeFor(error));
            } finally {
                clearTimeout(timeout);
            }
        }
    };
})();
