import assert from 'node:assert/strict';
import { test } from 'node:test';

import { Geodata, Router, ServiceError, TravelError, plainLabel, sameStreet, searchText, travelDistance } from './travel.js';

const json = (body, status = 200) => ({ ok: status < 400, status, json: async () => body });

const shop = { lat: 46.81393, lon: 7.15594, label: 'Avenue du Général-Guisan 1 <b>1700 Fribourg</b>' };
const bulle = { lat: 46.60516, lon: 7.06694, label: '<b>Bulle (FR)</b>' };

/** Answers geo.admin.ch searches from a table of search text → result. */
function fakeGeo(table, calls = []) {
  return async (url) => {
    const params = new URL(url).searchParams;
    calls.push([params.get('searchText'), params.get('origins')]);
    const hit = table[`${params.get('searchText')}|${params.get('origins')}`];
    return json({ results: hit ? [{ attrs: hit }] : [] });
  };
}

test('cleans labels and search texts', () => {
  assert.equal(plainLabel('Rue 1 <b>1700 Fribourg</b>'), 'Rue 1 1700 Fribourg');
  assert.equal(searchText('La Poya\nAvenue 1\n\n1700 Fribourg'), 'La Poya Avenue 1 1700 Fribourg');
  assert.equal(searchText('Rue 2, 1630 Bulle'), 'Rue 2 1630 Bulle');
});

test('accepts a found address only on the searched street', () => {
  assert.ok(sameStreet(['Avenue du Général Guisan 1'], 'Avenue du Général-Guisan 1 1700 Fribourg'));
  assert.ok(sameStreet(['Bahnhofstr. 5'], 'Bahnhofstrasse 5 3186 Düdingen'));
  assert.ok(sameStreet(['La Poya Fribourg', 'Av. de la Gare 3'], 'Avenue de la Gare 3 1700 Fribourg'));
  assert.ok(!sameStreet(['Unbekanntweg 3'], 'Chemin Paul-Messerli 3 1630 Bulle'));
  assert.ok(!sameStreet(['12'], 'Rue 12 1630 Bulle'));
});

test('finds the building, or else the place', async () => {
  const calls = [];
  const geo = new Geodata(fakeGeo({
    'Avenue 1 1700 Fribourg|address': shop,
    '1630 Bulle|zipcode,gg25': bulle,
  }, calls));
  assert.deepEqual(await geo.locate('Avenue 1\n1700 Fribourg'), {
    lat: shop.lat, lon: shop.lon, label: 'Avenue du Général-Guisan 1 1700 Fribourg', precise: true,
  });
  assert.deepEqual(await geo.locate('Unbekannte Strasse 9\n1630 Bulle'), {
    lat: bulle.lat, lon: bulle.lon, label: 'Bulle (FR)', precise: false,
  });
  assert.deepEqual(calls.at(-1), ['1630 Bulle', 'zipcode,gg25']);
  assert.equal(await geo.locate('  \n '), null);
  // Without a street, only the place is searched, never some building.
  calls.length = 0;
  assert.equal((await geo.locate('1630 Bulle')).precise, false);
  assert.deepEqual(calls, [['1630 Bulle', 'zipcode,gg25']]);
});

test('routes with the key and coordinates as longitude, latitude', async () => {
  let sent;
  const router = new Router('ors-key', async (url, init) => {
    sent = { url, init };
    return json({ routes: [{ summary: { distance: 31456.7, duration: 1930 } }] });
  });
  assert.deepEqual(await router.drive(shop, bulle), { metres: 31456.7, seconds: 1930 });
  assert.equal(sent.init.headers.Authorization, 'ors-key');
  assert.deepEqual(JSON.parse(sent.init.body).coordinates, [[shop.lon, shop.lat], [bulle.lon, bulle.lat]]);
});

test('reports service errors with their status', async () => {
  const router = new Router('bad', async () => json({ error: { message: 'Access to this API has been disallowed' } }, 403));
  await assert.rejects(router.drive(shop, bulle), (e) => e instanceof ServiceError && e.status === 403);
});

test('measures the one-way distance from the shop to the customer', async () => {
  const geo = new Geodata(fakeGeo({
    'La Poya Fribourg Avenue 1 1700 Fribourg|address': shop,
    'Grand-Rue 5 1630 Bulle|address': { ...bulle, label: 'Grand-Rue 5 <b>1630 Bulle</b>' },
  }));
  const router = new Router('k', async () => json({ routes: [{ summary: { distance: 31456.7, duration: 1930 } }] }));
  assert.deepEqual(
    await travelDistance(geo, router, 'La Poya Fribourg\nAvenue 1\n1700 Fribourg', 'Grand-Rue 5\n1630 Bulle'),
    { km: 31.5, minutes: 32, from: 'Avenue du Général-Guisan 1 1700 Fribourg', to: 'Grand-Rue 5 1630 Bulle', precise: true },
  );
});

test('says which address was not found', async () => {
  const router = new Router('k', async () => assert.fail('no route without addresses'));
  const onlyShop = new Geodata(fakeGeo({ 'Avenue 1 1700 Fribourg|address': shop }));
  await assert.rejects(
    travelDistance(onlyShop, router, 'Avenue 1\n1700 Fribourg', 'Nirgendwo'),
    (e) => e instanceof TravelError && /Kunden/.test(e.message),
  );
  await assert.rejects(
    travelDistance(new Geodata(fakeGeo({})), router, 'Avenue 1\n1700 Fribourg', 'Nirgendwo'),
    (e) => e instanceof TravelError && /Betriebs/.test(e.message),
  );
});
