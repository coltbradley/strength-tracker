// Small GPX 1.0/1.1 reader (ST-115): track or route points with elevation,
// and waypoints. No dependencies; it reads only the elements we use and
// ignores the rest. Untrusted input: names are entity-decoded and returned
// as plain strings, never evaluated.

export class GpxError extends Error {}

const ENTITIES = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'" };

export function decodeXmlText(s) {
  return s
    .replace(/<!\[CDATA\[([\s\S]*?)\]\]>/g, '$1')
    .replace(/&(#x[0-9a-f]+|#\d+|[a-z]+);/gi, (m, e) => {
      if (e[0] === '#') {
        const cp = e[1].toLowerCase() === 'x' ? parseInt(e.slice(2), 16) : parseInt(e.slice(1), 10);
        return Number.isFinite(cp) && cp > 0 && cp <= 0x10ffff ? String.fromCodePoint(cp) : '';
      }
      return ENTITIES[e.toLowerCase()] ?? m;
    })
    .trim();
}

function attr(tag, name) {
  const m = new RegExp(`\\b${name}\\s*=\\s*(["'])([^"']*)\\1`).exec(tag);
  return m ? m[2] : null;
}

function child(body, name) {
  const m = new RegExp(`<(?:\\w+:)?${name}\\b[^>]*>([\\s\\S]*?)</(?:\\w+:)?${name}>`).exec(body);
  return m ? decodeXmlText(m[1]) : null;
}

function readPoints(xml, tagName) {
  const out = [];
  const re = new RegExp(`<${tagName}\\b([^>]*?)(?:/>|>([\\s\\S]*?)</${tagName}>)`, 'g');
  let m;
  while ((m = re.exec(xml))) {
    const lat = Number(attr(m[1], 'lat'));
    const lon = Number(attr(m[1], 'lon'));
    if (!Number.isFinite(lat) || !Number.isFinite(lon) || Math.abs(lat) > 90 || Math.abs(lon) > 180) {
      throw new GpxError(`<${tagName}> ${out.length + 1} has an invalid lat/lon`);
    }
    const body = m[2] ?? '';
    const eleText = child(body, 'ele');
    const ele = eleText == null || eleText === '' ? null : Number(eleText);
    if (ele != null && !Number.isFinite(ele)) throw new GpxError(`<${tagName}> ${out.length + 1} has an invalid <ele>`);
    out.push({ lat, lon, ele, name: child(body, 'name'), type: child(body, 'type'), sym: child(body, 'sym') });
  }
  return out;
}

/** Parse GPX text to {name, points: [{lat, lon, ele}], waypoints: [{lat, lon, ele, name, type, sym}]}. */
export function parseGpx(xml) {
  if (typeof xml !== 'string' || !/<gpx\b/.test(xml)) throw new GpxError('not a GPX file (no <gpx> element)');
  const clean = xml.replace(/<!--[\s\S]*?-->/g, '');
  let points = readPoints(clean, 'trkpt');
  if (points.length === 0) points = readPoints(clean, 'rtept');
  if (points.length < 2) throw new GpxError('GPX has fewer than 2 track or route points');
  const waypoints = readPoints(clean, 'wpt');
  const trk = /<trk\b[^>]*>([\s\S]*?)<\/trk>/.exec(clean) ?? /<rte\b[^>]*>([\s\S]*?)<\/rte>/.exec(clean);
  const name = (trk && child(trk[1].split(/<trkseg|<rtept/)[0], 'name')) || child(clean.split(/<wpt|<trk|<rte/)[0], 'name');
  return { name, points: points.map(({ lat, lon, ele }) => ({ lat, lon, ele })), waypoints };
}
