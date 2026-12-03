import 'package:flutter_test/flutter_test.dart';
import 'package:opencpn_sync/nmea.dart';
import 'package:opencpn_sync/projection.dart';

void main() {
  test('position, speed and course out of RMC', () {
    final fix = shipFromSentence(r'$GPRMC,120000,A,5430.000,N,01836.000,E,5.0,90.0,301126,,*1A')!;
    expect([fix.lat, fix.lon, fix.sog, fix.cog], [54.5, 18.6, 5.0, 90.0]);
    final south = shipFromSentence(r'$GPRMC,120000,A,3330.000,S,15115.000,W,,,301126,,*00')!;
    expect([south.lat, south.lon, south.sog], [-33.5, -151.25, null]);
  });

  test('a fix marked invalid says nothing', () {
    expect(shipFromSentence(r'$GPRMC,120000,V,5430.000,N,01836.000,E,5.0,90.0,301126,,*00'), isNull);
    expect(shipFromSentence(r'$GPGLL,5430.000,N,01836.000,E,120000,V*00'), isNull);
    expect(shipFromSentence(r'$GPGGA,120000,5430.000,N,01836.000,E,0,00,,,M,,M,,*00'), isNull);
    expect(shipFromSentence(r'$IIMTW,18.5,C*1F'), isNull);
    expect(shipFromSentence(''), isNull);
    expect(shipFromSentence(r'$GP'), isNull);
  });

  test('GLL, GGA and HDT', () {
    expect(shipFromSentence(r'$GPGLL,5430.000,N,01836.000,E,120000,A*00')!.lat, 54.5);
    expect(shipFromSentence(r'$GPGGA,120000,5430.000,N,01836.000,E,1,08,,,M,,M,,*00')!.lon, 18.6);
    expect(shipFromSentence(r'$HCHDT,271.5,T*00')!.heading, 271.5);
  });

  test('a later sentence fills in what it knows and keeps the rest', () {
    const start = ShipFix(lat: 1, lon: 2, sog: 3);
    final merged = start.merge(const ShipFix(heading: 90, sog: 4));
    expect([merged.lat, merged.lon, merged.sog, merged.heading], [1, 2, 4, 90]);
    expect(const ShipFix(sog: 1).hasPosition, isFalse);
  });

  test('AIS class A position report', () {
    // MMSI 261000123 at 54.55 N 18.75 E, course 135.
    final report = AisDecoder().add('!AIVDM,1,1,,A,13pr;fh01aQEm:PO=cT5AT>t0000,0*4F')!;
    expect(report.mmsi, 261000123);
    expect(report.lat, closeTo(54.55, 1e-6));
    expect(report.lon, closeTo(18.75, 1e-6));
    expect(report.cog, 135.0);
  });

  test('the own transponder is not a target, and noise is ignored', () {
    final ais = AisDecoder();
    expect(ais.add('!AIVDO,1,1,,A,13pr;fh01aQEm:PO=cT5AT>t0000,0*4D'), isNull);
    expect(ais.add('!AIVDM,1,1,,A,,0*00'), isNull);
    expect(ais.add('!AIVDM,1,1,,A,ÿÿ,0*00'), isNull);
    expect(ais.add('!AIVDM'), isNull);
    // The second part of a message whose first part never came.
    expect(ais.add('!AIVDM,2,2,3,B,1@0000000000000,2*55'), isNull);
  });

  test('a name in a message of two parts', () {
    final ais = AisDecoder();
    // Type 5 (static data), split over two sentences.
    expect(ais.add('!AIVDM,2,1,3,B,55P5TL01VIaAL@7WKO@mBplU@<PDhh000000001S;AJ::4A80?4i@E53,0*3E'), isNull);
    final report = ais.add('!AIVDM,2,2,3,B,1@0000000000000,2*55')!;
    expect(report.mmsi, 369190000);
    expect(report.name, 'MT.MITCHELL');
    expect(report.lat, isNull);
  });

  test('position and course out of NMEA 2000', () {
    // -33.5, 151.25 as 1e-7 degrees, little endian.
    final fix = shipFromPgn(129025, '404e08ec20eb265a')!;
    expect(fix.lat, closeTo(-33.5, 1e-6));
    expect(fix.lon, closeTo(151.25, 1e-6));
    // COG pi/2 rad, SOG 2.5 m/s.
    final course = shipFromPgn(129026, '00fc5c3dfa00ffff')!;
    expect(course.cog, closeTo(90, 0.01));
    expect(course.sog, closeTo(4.86, 0.01));
    expect(shipFromPgn(129026, '00fcffffffffffff')!.cog, isNull);
    expect(shipFromPgn(129025, 'zz'), isNull);
    expect(shipFromPgn(129025, '0102'), isNull);
    expect(shipFromPgn(130306, '0000000000000000'), isNull);
  });

  test('zoom levels and the scale OpenCPN shares are the same thing', () {
    for (final zoom in [1.0, 7.0, 11.5, 18.0]) {
      expect(zoomOfPpm(ppmOfZoom(zoom)), closeTo(zoom, 1e-9));
    }
    // At zoom 0 the world is one tile wide.
    expect(xOfLon(180, 0) - xOfLon(-180, 0), 256);
    for (final lat in [-60.0, 0.0, 54.5]) {
      expect(latOfY(yOfLat(lat, 9), 9), closeTo(lat, 1e-9));
    }
    expect(lonOfX(xOfLon(18.6, 12), 12), closeTo(18.6, 1e-9));
  });
}
