/// Web Mercator, and the scale OpenCPN shares as "pixels per metre".
library;

import 'dart:math' as math;

const tileSize = 256.0;
const _worldMetres = 40075016.686;

/// Width of the world in pixels at a zoom level (which need not be whole).
double worldSize(double zoom) => tileSize * math.pow(2, zoom);

double xOfLon(double lon, double zoom) => (lon + 180) / 360 * worldSize(zoom);

double yOfLat(double lat, double zoom) {
  final s = math.sin(lat.clamp(-85.0511, 85.0511) * math.pi / 180);
  return (0.5 - math.log((1 + s) / (1 - s)) / (4 * math.pi)) * worldSize(zoom);
}

double lonOfX(double x, double zoom) => x / worldSize(zoom) * 360 - 180;

double latOfY(double y, double zoom) {
  final n = math.pi - 2 * math.pi * y / worldSize(zoom);
  return 180 / math.pi * math.atan((math.exp(n) - math.exp(-n)) / 2);
}

/// OpenCPN's view scale (pixels per metre at the equator) as a zoom level.
double zoomOfPpm(double ppm) => math.log(ppm * _worldMetres / tileSize) / math.ln2;

double ppmOfZoom(double zoom) => worldSize(zoom) / _worldMetres;
