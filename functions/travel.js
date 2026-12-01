// Driving distance from the shop to a customer, for the travel price.
//
// Addresses are found with the federal geodata search (geo.admin.ch, no
// account) and the route is calculated by OpenRouteService (free account,
// key in the secret ORS_API_KEY).

const GEO_ADMIN = 'https://api3.geo.admin.ch/rest/services/api/SearchServer';
// api.openrouteservice.org was retired in favour of api.heigit.org (2026).
const ORS = 'https://api.heigit.org/openrouteservice/v2/directions/driving-car';

/** A problem the user can fix, e.g. an address that cannot be found. */
export class TravelError extends Error {}

/** A failed call to one of the services. */
export class ServiceError extends Error {
  constructor(service, status, message) {
    super(message);
    this.service = service;
    this.status = status;
  }
}

/** "Avenue du Général-Guisan 1 <b>1700 Fribourg</b>" without the markup. */
export function plainLabel(label) {
  return String(label ?? '').replace(/<[^>]*>/g, '').replace(/\s+/g, ' ').trim();
}

/** The address lines as one search text, e.g. "Rue 1 1700 Fribourg". */
export function searchText(address) {
  return String(address ?? '')
    .split(/[\n,]+/)
    .map((s) => s.trim())
    .filter(Boolean)
    .join(' ');
}

/** Lower case without accents and anything but letters and digits. */
function squash(text) {
  return String(text).normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase().replace(/[^a-z0-9]/g, '');
}

/**
 * Whether a found address is on one of the searched streets. The search is
 * fuzzy and returns some other street for one it does not know; the longest
 * word of the street ("Bahnhofstr." → "bahnhofstr") must appear in it.
 */
export function sameStreet(streetLines, label) {
  const found = squash(label);
  return streetLines.some((line) => {
    const words = String(line).split(/[^\p{L}]+/u).map(squash).filter((w) => w.length >= 3);
    const longest = words.sort((a, b) => b.length - a.length)[0];
    return longest !== undefined && found.includes(longest);
  });
}

export class Geodata {
  constructor(fetchImpl = fetch) {
    this.fetch = fetchImpl;
  }

  async search(text, origins) {
    const url = new URL(GEO_ADMIN);
    url.search = new URLSearchParams({
      searchText: text,
      type: 'locations',
      origins,
      sr: '4326',
      limit: '1',
    }).toString();
    const response = await this.fetch(url, { headers: { Accept: 'application/json' } });
    if (!response.ok) throw new ServiceError('geo.admin.ch', response.status, `Adresssuche: ${response.status}`);
    const body = await response.json();
    const attrs = body?.results?.[0]?.attrs;
    if (!attrs || typeof attrs.lat !== 'number' || typeof attrs.lon !== 'number') return null;
    return { lat: attrs.lat, lon: attrs.lon, label: plainLabel(attrs.label) };
  }

  /**
   * The exact building when the street is known, otherwise the postal code
   * or municipality. Null if nothing matches.
   */
  async locate(address) {
    const parts = String(address ?? '')
      .split(/[\n,]+/)
      .map((s) => s.trim())
      .filter(Boolean);
    if (!parts.length) return null;
    // Without a street, the address search returns some building in the
    // town; only search buildings when a street comes before the place.
    if (parts.length > 1) {
      const exact = await this.search(parts.join(' '), 'address');
      if (exact && sameStreet(parts.slice(0, -1), exact.label)) return { ...exact, precise: true };
    }
    // The place: postal code and town, the last line.
    const rough = await this.search(parts.at(-1), 'zipcode,gg25');
    return rough ? { ...rough, precise: false } : null;
  }
}

export class Router {
  constructor(apiKey, fetchImpl = fetch) {
    this.apiKey = apiKey;
    this.fetch = fetchImpl;
  }

  /** Driving distance in metres and time in seconds, one way. */
  async drive(from, to) {
    const response = await this.fetch(ORS, {
      method: 'POST',
      headers: {
        Authorization: this.apiKey,
        Accept: 'application/json',
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({ coordinates: [[from.lon, from.lat], [to.lon, to.lat]] }),
    });
    if (!response.ok) {
      let message = `Routenberechnung: ${response.status}`;
      try {
        const body = await response.json();
        if (body?.error?.message) message = body.error.message;
      } catch {
        // Keep the status message.
      }
      throw new ServiceError('openrouteservice', response.status, message);
    }
    const body = await response.json();
    const route = body?.routes?.[0];
    if (!route) throw new TravelError('Für diese Adresse wurde keine Strassenroute gefunden.');
    // The summary leaves out zero values, e.g. for the same building.
    return { metres: route.summary?.distance ?? 0, seconds: route.summary?.duration ?? 0 };
  }
}

/**
 * One-way driving distance from the shop to the customer, with the places
 * that were found so the user can check them.
 */
export async function travelDistance(geodata, router, shopAddress, customerAddress) {
  const [from, to] = await Promise.all([
    geodata.locate(shopAddress),
    geodata.locate(customerAddress),
  ]);
  if (!from) throw new TravelError('Die Adresse des Betriebs wurde nicht gefunden. Bitte in den Einstellungen prüfen.');
  if (!to) throw new TravelError('Die Adresse des Kunden wurde nicht gefunden.');
  const { metres, seconds } = await router.drive(from, to);
  return {
    km: Math.round(metres / 100) / 10,
    minutes: Math.round(seconds / 60),
    from: from.label,
    to: to.label,
    precise: to.precise,
  };
}
