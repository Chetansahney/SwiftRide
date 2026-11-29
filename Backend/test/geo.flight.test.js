// Identical lookups made at the same moment share one request, and a fallback
// estimate is kept for minutes, not hours. No network: the map servers are
// faked, and every request to them is counted.
process.env.NODE_ENV = 'test';
const { test, mock, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const axios = require('axios');

const calls = [];
let routerDown = false;
const realCreate = axios.create.bind(axios);
axios.create = (...args) => {
    const instance = realCreate(...args);
    instance.get = async (url) => {
        const service = /\/(nearest|table|route)\/v1/.exec(url)?.[1] || 'search';
        calls.push(service);
        await new Promise((resolve) => setTimeout(resolve, 20));
        if (service === 'search') return { data: { features: [] } };
        if (routerDown) throw new Error('timeout of 10000ms exceeded');
        if (service === 'nearest') {
            const [lng, lat] = url.split('/').pop().split(',').map(Number);
            return { data: { code: 'Ok', waypoints: [{ distance: 4, location: [lng, lat] }] } };
        }
        if (service === 'table') return { data: { code: 'Ok', durations: [[600]], distances: [[5000]] } };
        return { data: { code: 'Ok', routes: [{ distance: 5000, duration: 600, geometry: { coordinates: [[88.35, 22.55], [88.43, 22.57]] } }] } };
    };
    return instance;
};
const geo = require('../services/geo');

const count = (service) => calls.filter((c) => c === service).length;
beforeEach(() => {
    calls.length = 0;
    routerDown = false;
});

test('the fare, the distance line and the map line share one route calculation', async () => {
    const from = { lat: 22.5535, lng: 88.351 };
    const to = { lat: 22.5726, lng: 88.4339 };
    const results = await Promise.all([geo.route(from, to), geo.route(from, to), geo.route(from, to)]);
    assert.equal(count('route'), 1, 'one route request, not three');
    assert.equal(count('nearest'), 2, 'each end snapped once');
    assert.equal(results[0].estimated, false);
    assert.deepEqual(results[1], results[0]);
    assert.deepEqual(results[2], results[0]);
    // And answered from memory afterwards.
    await geo.route(from, to);
    assert.equal(count('route'), 1);
});

test('the same search typed in several places at once is asked once', async () => {
    await Promise.all([geo.suggest('salt lake sector v'), geo.suggest('Salt Lake  Sector V'), geo.geocode('salt lake sector v')]);
    assert.equal(count('search'), 1);
});

test('when the router is down, the estimate is kept for minutes, then the real road is tried again', async () => {
    const from = { lat: 22.5186, lng: 88.383 };
    const to = { lat: 22.5867, lng: 88.417 };
    mock.timers.enable({ apis: ['Date'], now: Date.now() });
    try {
        routerDown = true;
        const first = await geo.route(from, to);
        assert.equal(first.estimated, true, 'falls back to an estimate');

        // Back up, but within the 10 minutes: the rider still books at the price they saw.
        routerDown = false;
        calls.length = 0;
        assert.deepEqual(await geo.route(from, to), first);
        assert.equal(calls.length, 0, 'served from memory');

        // 11 minutes later the real road is used (it used to stay an estimate for 6 hours).
        mock.timers.tick(11 * 60 * 1000);
        const later = await geo.route(from, to);
        assert.equal(later.estimated, false);
        assert.equal(count('route'), 1);
    } finally {
        mock.timers.reset();
    }
});
