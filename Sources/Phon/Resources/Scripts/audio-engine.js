(() => {
    'use strict';

    const bridge = window.__ytmNative;
    if (location.origin !== 'https://music.youtube.com' || !bridge || bridge.audio) return;

    const frequencies = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000];
    const edges = [20, 80, 250, 800, 4000, 16000];
    const targetTilt = [3, 3, 0, -4, -12];
    const bandGroups = [0, 0, 1, 2, 2, 3, 3, 4, 4, 4];
    const filterTypes = { PK: 'peaking', LSC: 'lowshelf', HSC: 'highshelf' };
    const vibeCurves = {
        balanced:        [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
        pop_vocal:       [0, 0, 0, -0.7, -0.3, 0.2, 1, 0.8, 0.5, 0.3],
        electronic_bass: [0.3, 0.8, 0, -0.8, -0.4, 0, 0, 0.2, 0.3, 0],
        acoustic_jazz:   [0, 0.1, 0.3, 0, 0, 0.3, 0.5, 0, 0.6, 0.7],
        rock_dense:      [0, 0.2, 0.3, -0.2, 0, 0, -0.3, -1.5, -0.6, 0]
    };

    const clamp = (value, min, max) => Math.max(min, Math.min(max, value));
    const dbGain = db => 10 ** (db / 20);
    const flatBands = () => frequencies.map(() => 0);
    const graphs = new WeakMap();
    let nativeEngine = false;
    let config = null;
    let context = null;
    let video = null;
    let graph = null;
    let trackID = null;
    let telemetryEnabled = false;
    let analysisTimer = null;
    let telemetryTimer = null;
    let recoveryTimer = null;
    let recoveryAttempts = 0;
    let sleep = null;
    let lastReady = '';
    let observedUpdate = false;

    const mediaEvents = ['play', 'playing', 'pause', 'waiting', 'ended', 'emptied', 'loadedmetadata', 'timeupdate'];
    const isPlaying = () => Boolean(video && !video.paused && !video.ended);
    const wetEnabled = () => Boolean(config?.masterEnabled && !config.bypassCompare &&
        (config.headphone || config.mode === 'smart' || config.bands.some(gain => gain !== 0) ||
         config.stereoWidth !== 1 || config.loudnessEnabled || config.microFadeEnabled));

    function reportReady() {
        if (nativeEngine) return;
        const payload = {
            attached: Boolean(graph && !graph.failed && !graph.pcmUnavailable), sampleRate: context?.sampleRate ?? 0
        };
        const serialized = JSON.stringify(payload);
        if (serialized === lastReady) return;
        lastReady = serialized;
        bridge.post('audioReady', payload);
    }

    function smooth(parameter, value, timeConstant = 0.20) {
        const now = context.currentTime;
        parameter.cancelScheduledValues(now);
        parameter.setTargetAtTime(value, now, timeConstant);
    }

    function ramp(parameter, from, to, duration) {
        const now = context.currentTime;
        parameter.cancelScheduledValues(now);
        parameter.setValueAtTime(from, now);
        parameter.linearRampToValueAtTime(to, now + duration);
    }

    function gain(value = 1) {
        const node = context.createGain();
        node.gain.value = value;
        return node;
    }

    function widthMatrix() {
        // L' = (L+R)/2 + width*(L-R)/2; R' = (L+R)/2 - width*(L-R)/2.
        const input = gain();
        input.channelCount = 2;
        input.channelCountMode = 'explicit';
        input.channelInterpretation = 'speakers'; // Duplicate mono before splitting.
        const splitter = context.createChannelSplitter(2);
        const merger = context.createChannelMerger(2);
        input.connect(splitter);
        const direct = [gain(), gain()];
        const cross = [gain(0), gain(0)];
        for (let channel = 0; channel < 2; channel++) {
            splitter.connect(direct[channel], channel);
            splitter.connect(cross[channel], channel);
            direct[channel].connect(merger, 0, channel);
            cross[channel].connect(merger, 0, 1 - channel);
        }
        return { input, output: merger, direct, cross };
    }

    function applyWidth(handle, width, timeConstant) {
        if (handle.appliedWidth === width) return;
        handle.appliedWidth = width;
        handle.width.direct.forEach(node => smooth(node.gain, (1 + width) / 2, timeConstant));
        handle.width.cross.forEach(node => smooth(node.gain, (1 - width) / 2, timeConstant));
    }

    function analyser() {
        const node = context.createAnalyser();
        node.fftSize = 2048;
        node.smoothingTimeConstant = 0;
        return node;
    }

    function buildGraph() {
        const input = gain();
        const dry = gain();
        const drySleep = gain();
        const wet = gain(0);
        const preamp = gain();
        const layer1 = Array.from({ length: 12 }, () => context.createBiquadFilter());
        const layer2 = frequencies.map(frequency => {
            const node = context.createBiquadFilter();
            node.type = 'peaking';
            node.frequency.value = frequency;
            node.Q.value = 1.41;
            return node;
        });
        for (const node of layer1) node.type = 'peaking';
        const width = widthMatrix();
        const loudness = gain();
        const fade = gain();
        const wetSleep = gain();
        const limiter = context.createDynamicsCompressor();
        limiter.threshold.value = -1;
        limiter.knee.value = 6;
        limiter.ratio.value = 20;
        limiter.attack.value = 0.001;
        limiter.release.value = 0.08;
        const analysis = analyser();
        const spectrum = analyser();
        const chain = [preamp, ...layer1, ...layer2, width.input];
        for (let i = 1; i < chain.length; i++) chain[i - 1].connect(chain[i]);
        width.output.connect(loudness).connect(fade).connect(wetSleep).connect(limiter).connect(wet);
        // Use the unprocessed input for decisions so the engine does not chase
        // its own EQ or loudness corrections. Meter the processed output.
        input.connect(dry).connect(drySleep);
        wet.connect(spectrum);

        return {
            input, dry, drySleep, wet, preamp, layer1, layer2, width, loudness, fade, wetSleep, limiter,
            analysis, spectrum, outputConnected: false, wetConnected: false, wetActive: false, failed: false,
            analysisConnected: false,
            pcmUnavailable: false, receivedPCM: false, zeroSince: null,
            disableTimer: null, calibrationTimer: null,
            profileKey: '', awaitingPlayback: false, pendingPause: null, pauseTimer: null, appliedWidth: 1,
            spectrumValues: new Float32Array(spectrum.frequencyBinCount),
            fft: new Float32Array(analysis.frequencyBinCount),
            samples: new Float32Array(analysis.fftSize),
            spectrumBars: new Array(32).fill(0),
            signal: { fast: null, slow: null, remixUntil: 0, lastTime: null, adaptive: flatBands(),
                      vibe: 'balanced', loudnessDB: 0 }
        };
    }

    // Capture only sources Web Audio can read. Same-origin MSE blob URLs are
    // used by YouTube Music; capturing a tainted URL would output silence.
    function safeSource(element) {
        if (!element?.currentSrc) return false;
        try { return new URL(element.currentSrc, location.href).origin === location.origin; }
        catch { return false; }
    }

    function ensureGraph() {
        if (nativeEngine || !video || graph || !isPlaying() || !wetEnabled() || !safeSource(video)) return;
        if (!context) {
            try {
                const AudioContext = window.AudioContext || window.webkitAudioContext;
                context = new AudioContext();
                context.addEventListener('statechange', contextChanged);
            } catch {
                return;
            }
        }
        // Until the context is running, leave playback owned by the media element.
        if (context.state !== 'running') {
            resume();
            return;
        }

        if (graphs.has(video)) return;

        let handle;
        try {
            handle = buildGraph();
            connectOutput(handle);
        } catch {
            graphs.set(video, null);
            return;
        }

        let mediaSource;
        try {
            mediaSource = context.createMediaElementSource(video);
            mediaSource.connect(handle.input);
            graphs.set(video, handle);
            graph = handle;
        } catch {
            graphs.set(video, null);
            handle.drySleep.disconnect();
            handle.wet.disconnect();
            // Once captured, the element must still have an output route.
            if (mediaSource) mediaSource.connect(context.destination);
        }
    }

    function connectOutput(handle) {
        if (handle.outputConnected) return;
        handle.drySleep.connect(context.destination);
        handle.wet.connect(context.destination);
        handle.outputConnected = true;
    }

    function parkGraph(handle) {
        clearTimeout(handle.disableTimer);
        handle.disableTimer = null;
        disconnectWet(handle);
        connectAnalysis(handle, false);
        handle.wetActive = false;
        ramp(handle.dry.gain, 1, 1, 0);
        ramp(handle.wet.gain, 0, 0, 0);
        handle.drySleep.disconnect(context.destination);
        handle.wet.disconnect(context.destination);
        handle.outputConnected = false;
    }

    function connectWet(handle) {
        if (handle.wetConnected) return;
        handle.input.connect(handle.preamp);
        handle.wetConnected = true;
    }

    function disconnectWet(handle) {
        if (!handle.wetConnected) return;
        handle.input.disconnect(handle.preamp);
        handle.wetConnected = false;
    }

    function connectAnalysis(handle, enabled) {
        if (handle.analysisConnected === enabled) return;
        if (enabled) handle.input.connect(handle.analysis);
        else {
            handle.input.disconnect(handle.analysis);
            handle.zeroSince = null;
        }
        handle.analysisConnected = enabled;
    }

    function route(handle, useWet) {
        if (handle.wetActive === useWet) return;
        handle.wetActive = useWet;
        clearTimeout(handle.disableTimer);
        handle.disableTimer = null;
        if (useWet) connectWet(handle);
        smooth(handle.dry.gain, useWet ? 0 : 1, 0.012);
        smooth(handle.wet.gain, useWet ? 1 : 0, 0.012);
        if (!useWet) {
            handle.disableTimer = setTimeout(() => {
                handle.disableTimer = null;
                disconnectWet(handle);
                ramp(handle.dry.gain, 1, 1, 0);
                ramp(handle.wet.gain, 0, 0, 0);
            }, 100);
        }
    }

    function applyCalibration(handle, profile) {
        const key = JSON.stringify(profile ?? null);
        if (key === handle.profileKey) return;
        const hadProfile = handle.profileKey !== '' && handle.profileKey !== 'null';
        handle.profileKey = key;
        clearTimeout(handle.calibrationTimer);
        handle.calibrationTimer = null;

        const configure = () => {
            handle.calibrationTimer = null;
            const filters = profile?.filters ?? [];
            handle.layer1.forEach((node, index) => {
                const filter = filters[index];
                node.type = filterTypes[filter?.type] ?? 'peaking';
                node.frequency.value = clamp(filter?.frequency ?? 1000, 20, context.sampleRate / 2);
                node.Q.value = filter?.q ?? 1;
                smooth(node.gain, filter?.gain ?? 0);
            });
            smooth(handle.preamp.gain, dbGain(clamp(profile?.preampDB ?? 0, -120, 24)));
        };

        if (hadProfile && handle.wetActive && isPlaying()) {
            // Changing a filter type is discrete. First bring its gain to unity
            // while preserving the existing preamp headroom.
            handle.layer1.forEach(node => smooth(node.gain, 0, 0.012));
            handle.calibrationTimer = setTimeout(configure, 85);
        } else {
            configure();
        }
    }

    function applyBands(handle, values, timeConstant = 0.20) {
        handle.layer2.forEach((node, index) => smooth(node.gain, values[index], timeConstant));
    }

    function configureRoute() {
        const useWet = wetEnabled() && !graph.pcmUnavailable;
        if (useWet) {
            applyCalibration(graph, config.headphone);
            const bands = config.mode === 'smart' ? graph.signal.adaptive : config.bands;
            applyBands(graph, bands, config.mode === 'custom' ? 0.025 : 0.20);
            const extraWidth = config.mode === 'smart' && graph.signal.vibe === 'electronic_bass'
                ? 0.12 * config.intensity : 0;
            applyWidth(graph, clamp(config.stereoWidth + extraWidth, 0.6, 1.5), 0.025);
            if (!config.loudnessEnabled) {
                graph.signal.loudnessDB = 0;
                smooth(graph.loudness.gain, 1);
            }
        } else if (graph.calibrationTimer !== null) {
            clearTimeout(graph.calibrationTimer);
            graph.calibrationTimer = null;
            graph.profileKey = '';
        }
        if (!useWet || !config.microFadeEnabled) {
            completePause(graph);
            ramp(graph.fade.gain, 1, 1, 0);
        }
        route(graph, useWet);
        // Keep the raw-signal probe connected even if the effects path fell
        // back to dry, so a silent introduction can recover on the same track.
        connectAnalysis(graph, wetEnabled());
    }

    function applyConfig() {
        if (!graph || graph.failed || !config) return;
        try {
            configureRoute();
        } catch {
            // The capture cannot be undone. Keep its dry path connected and
            // silence and detach the effects branch if a node rejects setup.
            graph.failed = true;
            graph.wetActive = false;
            clearTimeout(graph.disableTimer);
            clearTimeout(graph.calibrationTimer);
            completePause(graph);
            ramp(graph.dry.gain, 1, 1, 0);
            ramp(graph.wet.gain, 0, 0, 0);
            disconnectWet(graph);
            connectAnalysis(graph, false);
            reportReady();
        }
    }

    function syncVideo() {
        observedUpdate = false;
        if (nativeEngine) return;
        const next = bridge.currentVideo();
        if (next !== video) {
            const hadGraph = Boolean(graph);
            for (const event of mediaEvents) video?.removeEventListener(event, mediaEvent);
            if (graph) {
                completePause(graph);
                if (graph.calibrationTimer !== null) {
                    clearTimeout(graph.calibrationTimer);
                    graph.calibrationTimer = null;
                    graph.profileKey = '';
                }
                resetSleepGains(graph);
                if (video.isConnected) {
                    route(graph, false);
                    connectAnalysis(graph, false);
                } else parkGraph(graph);
            }
            video = next;
            graph = video ? graphs.get(video) ?? null : null;
            for (const event of mediaEvents) video?.addEventListener(event, mediaEvent);
            if (graph) {
                connectOutput(graph);
                graph.awaitingPlayback = false;
                applyConfig();
                if (isPlaying()) fadeIn();
                if (sleep) takeOverSleepFade();
            }
            syncGraph();
            if (hadGraph && sleep && !graph) {
                startNativeSleepFade();
            }
        } else if (!graph) {
            syncGraph();
        }
    }

    function syncGraph() {
        const previous = graph;
        ensureGraph();
        if (graph && graph !== previous) {
            if (sleep) takeOverSleepFade();
            applyConfig();
            if (isPlaying()) fadeIn();
        } else if (graph && !graph.wetActive && !graph.pcmUnavailable && wetEnabled()) {
            applyConfig();
        }
        updateTimers();
        reportReady();
    }

    function mediaEvent(event) {
        if (event.type === 'timeupdate') {
            checkMediaSignal();
            return;
        }
        if (event.type === 'play' || event.type === 'playing') {
            resume(true);
            const existing = graph;
            if (existing) existing.awaitingPlayback = false;
            syncGraph();
            if (existing && event.type === 'play') fadeIn();
        } else if (graph) {
            if (event.type === 'pause' || event.type === 'ended') {
                cancelPause(graph);
                graph.zeroSince = null;
                if (graph.wetActive && config?.microFadeEnabled) ramp(graph.fade.gain, 0, 0, 0);
            }
            if (event.type === 'waiting' || event.type === 'emptied') {
                graph.awaitingPlayback = true;
                graph.zeroSince = null;
            }
            if (event.type === 'loadedmetadata') resetMediaSignal();
        }
        if (!graph && event.type === 'loadedmetadata') syncGraph();
        updateTimers();
    }

    function contextChanged() {
        if (context.state === 'running') {
            clearTimeout(recoveryTimer);
            recoveryTimer = null;
            recoveryAttempts = 0;
            syncGraph();
            if (sleep) takeOverSleepFade();
        } else {
            updateTimers();
            if (context.state === 'interrupted' || context.state === 'suspended') resume();
        }
    }

    function resume(resetAttempts = false) {
        if (nativeEngine) return;
        if (resetAttempts) recoveryAttempts = 0;
        if (!context || !isPlaying() || context.state === 'running' || context.state === 'closed') return;
        try { context.resume().then(() => {
            if (context.state === 'running') contextChanged();
        }, () => {}); } catch {}
        // Some WebKit interruptions leave the first resume promise pending.
        if (graph && recoveryTimer === null && recoveryAttempts < 5) {
            recoveryTimer = setTimeout(() => {
                recoveryTimer = null;
                recoveryAttempts++;
                resume();
            }, 350);
        }
    }

    function fadeIn() {
        if (!graph?.wetActive || !config?.microFadeEnabled) return;
        cancelPause(graph);
        ramp(graph.fade.gain, 0, 1, 0.060);
    }

    function cancelPause(handle) {
        clearTimeout(handle.pauseTimer);
        handle.pauseTimer = null;
        handle.pendingPause = null;
    }

    function completePause(handle) {
        const action = handle.pendingPause;
        cancelPause(handle);
        action?.();
    }

    function pause(element, action, immediate) {
        if (nativeEngine) {
            action();
            return;
        }
        if (element !== video || !graph?.wetActive || !config?.microFadeEnabled ||
            !isPlaying() || context.state !== 'running' || immediate || sleep) {
            if (graph) cancelPause(graph);
            action();
            return;
        }
        if (graph.pendingPause) return;
        const handle = graph;
        ramp(handle.fade.gain, handle.fade.gain.value, 0, 0.060);
        handle.pendingPause = action;
        handle.pauseTimer = setTimeout(() => completePause(handle), 60);
    }

    function resetSleepGains(handle) {
        for (const node of [handle.wetSleep, handle.drySleep]) smooth(node.gain, 1, 0.025);
    }

    function takeOverSleepFade() {
        if (!sleep || !graph || graph.pcmUnavailable || context.state !== 'running') return false;
        bridge.resetFallbackFade();
        const remaining = Math.max(0, (sleep.deadline - performance.now()) / 1000);
        const level = clamp(remaining / sleep.duration, 0, 1);
        for (const node of [graph.wetSleep, graph.drySleep]) ramp(node.gain, level, 0, remaining);
        return true;
    }

    function startNativeSleepFade() {
        const remaining = Math.max(0, (sleep.deadline - performance.now()) / 1000);
        bridge.startFallbackFade(remaining, clamp(remaining / sleep.duration, 0, 1));
    }

    function handleSleepFade(action, duration) {
        if (nativeEngine) return false;
        if (action === 'reset') {
            sleep = null;
            if (graph) resetSleepGains(graph);
            return false;
        }
        if (action !== 'fadeOut' || !Number.isFinite(duration) || duration <= 0) return false;
        sleep ??= { duration, deadline: performance.now() + duration * 1000 };
        return takeOverSleepFade();
    }

    function trackChanged(id) {
        if (nativeEngine || id === trackID) return;
        trackID = id;
        if (graph) {
            graph.signal.remixUntil = context.currentTime + 1.5;
            resetMediaSignal();
        }
    }

    function resetMediaSignal() {
        graph.receivedPCM = false;
        graph.zeroSince = null;
        if (!graph.pcmUnavailable) return;
        graph.pcmUnavailable = false;
        applyConfig();
        if (sleep) takeOverSleepFade();
        reportReady();
    }

    function checkMediaSignal() {
        if (!graph?.analysisConnected || graph.receivedPCM) return;
        if (!isPlaying() || graph.awaitingPlayback || context.state !== 'running' ||
            video.readyState < 3 || video.muted || video.volume === 0) {
            graph.zeroSince = null;
            return;
        }
        graph.analysis.getFloatTimeDomainData(graph.samples);
        if (graph.samples.some(sample => sample !== 0)) {
            graph.receivedPCM = true;
            if (graph.pcmUnavailable) {
                graph.pcmUnavailable = false;
                applyConfig();
                if (sleep) takeOverSleepFade();
                updateTimers();
                reportReady();
            }
            return;
        }
        if (graph.pcmUnavailable) return;
        // Some WebKit media backends keep native playback but give Web Audio
        // no PCM. Give buffered, audible media time to provide a frame.
        graph.zeroSince ??= context.currentTime;
        if (context.currentTime - graph.zeroSince < 4) return;
        graph.pcmUnavailable = true;
        applyConfig();
        if (sleep) {
            resetSleepGains(graph);
            startNativeSleepFade();
        }
        updateTimers();
        reportReady();
    }

    function classify(bands, crest, pulse) {
        const [sub, bass, lowMid, presence, air] = bands;
        if (sub > lowMid + 5 && (pulse > 1.4 || crest > 10)) return 'electronic_bass';
        if (crest < 9 && presence > lowMid - 8 && air > presence - 14) return 'rock_dense';
        if (presence > bass - 5 && sub < bass + 2) return 'pop_vocal';
        if (crest > 12 && lowMid > sub + 1 && air > presence - 23) return 'acoustic_jazz';
        return 'balanced';
    }

    function analyse() {
        if (nativeEngine || !graph?.wetActive || !isPlaying() || graph.awaitingPlayback || context.state !== 'running') return;
        const { analysis, fft, samples, signal } = graph;
        const now = context.currentTime;
        const dt = signal.lastTime === null ? 0.1 : clamp(now - signal.lastTime, 0.05, 0.2);
        signal.lastTime = now;

        analysis.getFloatTimeDomainData(samples);
        let power = 0;
        let peak = 0;
        for (const value of samples) {
            power += value * value;
            peak = Math.max(peak, Math.abs(value));
        }
        const rmsDB = 10 * Math.log10(power / samples.length);
        if (rmsDB < -52) return;

        analysis.getFloatFrequencyData(fft);
        const step = context.sampleRate / analysis.fftSize;
        const powers = edges.slice(0, -1).map((min, index) => {
            const first = Math.max(1, Math.ceil(min / step));
            const end = Math.min(fft.length, Math.ceil(edges[index + 1] / step));
            let sum = 0;
            for (let i = first; i < end; i++) sum += 10 ** (fft[i] / 10);
            return sum;
        });
        const bandDB = powers.map(power => 10 * Math.log10(Math.max(1e-10, power)));
        const total = powers.reduce((sum, power) => sum + power, 0);
        if (config.loudnessEnabled && total > 0) {
            // Approximate K weighting: bass roll-off and a presence/treble shelf.
            const weights = [0.32, 0.83, 1, 1.35, 2.35];
            const weighted = powers.reduce((sum, power, index) => sum + power * weights[index], 0);
            const target = clamp(-14 - (rmsDB + 10 * Math.log10(weighted / total)), -4, 4);
            signal.loudnessDB += (target - signal.loudnessDB) * (1 - Math.exp(-dt / 3));
            smooth(graph.loudness.gain, dbGain(signal.loudnessDB), 0.10);
        }
        if (config.mode !== 'smart') return;

        const ema = (frame, tau) => frame?.map((value, i) =>
            value + (bandDB[i] - value) * (1 - Math.exp(-dt / tau))) ?? bandDB.slice();
        signal.fast = ema(signal.fast, 0.8);
        signal.slow = ema(signal.slow, now < signal.remixUntil ? 0.50 : 4.0);
        const crest = 20 * Math.log10(peak) - rmsDB;
        signal.vibe = classify(signal.slow, crest, Math.abs(signal.fast[0] - signal.slow[0]));
        const average = signal.slow.reduce((a, b) => a + b, 0) / signal.slow.length;
        signal.adaptive = bandGroups.map((group, index) => {
            const correction = clamp((targetTilt[group] - (signal.slow[group] - average)) * 0.16, -2.8, 3.0);
            return clamp((correction + vibeCurves[signal.vibe][index]) * config.intensity, -3.5, 4.5);
        });
        applyBands(graph, signal.adaptive);
        const width = config.stereoWidth + (signal.vibe === 'electronic_bass' ? 0.12 * config.intensity : 0);
        applyWidth(graph, clamp(width, 0.6, 1.5), 0.20);
    }

    function postTelemetry() {
        if (nativeEngine || !graph?.wetActive || !telemetryEnabled) return;
        const { spectrum, spectrumValues, spectrumBars, signal } = graph;
        if (isPlaying() && !graph.awaitingPlayback && context.state === 'running') {
            spectrum.getFloatFrequencyData(spectrumValues);
            const step = context.sampleRate / spectrum.fftSize;
            const high = Math.min(20000, context.sampleRate / 2);
            for (let i = 0; i < spectrumBars.length; i++) {
                const first = Math.max(1, Math.floor(20 * (high / 20) ** (i / 32) / step));
                const end = Math.min(spectrumValues.length, Math.max(first + 1,
                    Math.ceil(20 * (high / 20) ** ((i + 1) / 32) / step)));
                let peak = -Infinity;
                for (let bin = first; bin < end; bin++) peak = Math.max(peak, spectrumValues[bin]);
                const target = clamp((peak + 82) / 62, 0, 1);
                spectrumBars[i] += (target - spectrumBars[i]) * (target > spectrumBars[i] ? 0.72 : 0.35);
            }
        } else {
            spectrumBars.fill(0);
        }
        bridge.post('audioTelemetry', {
            spectrum: spectrumBars,
            adaptiveBands: config.mode === 'smart' ? signal.adaptive : flatBands(),
            vibeKey: config.mode === 'smart' ? signal.vibe : 'balanced',
            loudnessDeltaDB: signal.loudnessDB,
            headroomClipped: isPlaying() && graph.limiter.reduction < -0.75
        });
    }

    function updateTimers() {
        const active = Boolean(!nativeEngine && graph?.wetActive && isPlaying() && !graph.awaitingPlayback && context.state === 'running');
        if (!isPlaying() && recoveryTimer !== null) {
            clearTimeout(recoveryTimer);
            recoveryTimer = null;
        }
        if (active && (config.mode === 'smart' || config.loudnessEnabled)) {
            analysisTimer ??= setInterval(analyse, 100);
        } else if (analysisTimer !== null) {
            clearInterval(analysisTimer);
            analysisTimer = null;
            if (graph) graph.signal.lastTime = null;
        }
        if (active && telemetryEnabled) {
            telemetryTimer ??= setInterval(postTelemetry, 50);
        } else if (telemetryTimer !== null) {
            clearInterval(telemetryTimer);
            telemetryTimer = null;
            if (telemetryEnabled) postTelemetry();
        }
    }

    bridge.audio = {
        dispatch(type, payload) {
            if (type === 'setNativeEngine') {
                if (!payload.enabled || nativeEngine) return;
                nativeEngine = true;
                observer.disconnect();
                clearTimeout(recoveryTimer);
                recoveryTimer = null;
                if (graph) {
                    completePause(graph);
                    route(graph, false);
                    connectAnalysis(graph, false);
                }
                if (sleep) startNativeSleepFade();
                updateTimers();
                return;
            }
            if (nativeEngine) return;
            if (type === 'applyAudioConfig') {
                config = payload;
                syncVideo();
                applyConfig();
                updateTimers();
            } else if (type === 'setTelemetryEnabled') {
                telemetryEnabled = Boolean(payload.enabled);
                if (telemetryEnabled) postTelemetry();
                updateTimers();
            } else if (type === 'resumeAudio') {
                resume(true);
                syncVideo();
            }
        },
        pause, trackChanged, handleSleepFade
    };

    const observer = new MutationObserver(records => {
        if (observedUpdate) return;
        for (const record of records) {
            if ([...record.addedNodes, ...record.removedNodes].some(node =>
                node.nodeType === Node.ELEMENT_NODE && (node.matches('video') || node.querySelector('video')))) {
                observedUpdate = true;
                queueMicrotask(syncVideo);
                return;
            }
        }
    });
    observer.observe(document.documentElement, { childList: true, subtree: true });
    document.addEventListener('yt-navigate-finish', syncVideo);
    document.addEventListener('pointerdown', () => {
        if (!graph) syncVideo();
        resume(true);
    }, true);
    document.addEventListener('visibilitychange', () => { if (!document.hidden) resume(true); });
    queueMicrotask(() => {
        syncVideo();
        reportReady();
    });
})();
