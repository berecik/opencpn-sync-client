/// Reading what instruments say: NMEA 0183 sentences, AIS messages and the
/// NMEA 2000 PGNs that carry position and course. Pure Dart, no Flutter.
library;

import 'dart:math' as math;
import 'dart:typed_data';

/// What is known of the own ship; any part may be missing.
class ShipFix {
  final double? lat, lon;

  /// Speed over ground in knots, course over ground and heading in degrees.
  final double? sog, cog, heading;

  const ShipFix({this.lat, this.lon, this.sog, this.cog, this.heading});

  /// This fix with the parts [other] knows replaced.
  ShipFix merge(ShipFix other) => ShipFix(
        lat: other.lat ?? lat,
        lon: other.lon ?? lon,
        sog: other.sog ?? sog,
        cog: other.cog ?? cog,
        heading: other.heading ?? heading,
      );

  bool get hasPosition => lat != null && lon != null;
}

/// A report about another vessel (AIS).
class TargetReport {
  final int mmsi;
  final double? lat, lon, cog;
  final String? name;

  const TargetReport(this.mmsi, {this.lat, this.lon, this.cog, this.name});
}

double? _number(String text) {
  final value = double.tryParse(text);
  return value != null && value.isFinite ? value : null;
}

/// "5430.000","N" -> 54.5
double? _degrees(String text, String hemisphere) {
  final value = _number(text);
  if (value == null) return null;
  final whole = (value / 100).floorToDouble();
  final degrees = whole + (value - whole * 100) / 60;
  return hemisphere == 'S' || hemisphere == 'W' ? -degrees : degrees;
}

String _field(List<String> fields, int index) =>
    index < fields.length ? fields[index] : '';

/// What a sentence says about the own ship; null if nothing (another
/// sentence, or a fix marked invalid).
ShipFix? shipFromSentence(String sentence) {
  if (!sentence.startsWith(r'$') || sentence.length < 6) return null;
  final f = sentence.split('*').first.split(',');
  switch (f[0].substring(3)) {
    case 'RMC':
      if (_field(f, 2) != 'A') return null;
      return ShipFix(
        lat: _degrees(_field(f, 3), _field(f, 4)),
        lon: _degrees(_field(f, 5), _field(f, 6)),
        sog: _number(_field(f, 7)),
        cog: _number(_field(f, 8)),
      );
    case 'GLL':
      if (_field(f, 6) == 'V') return null;
      return ShipFix(
        lat: _degrees(_field(f, 1), _field(f, 2)),
        lon: _degrees(_field(f, 3), _field(f, 4)),
      );
    case 'GGA':
      if (_field(f, 6) == '0' || _field(f, 6).isEmpty) return null;
      return ShipFix(
        lat: _degrees(_field(f, 2), _field(f, 3)),
        lon: _degrees(_field(f, 4), _field(f, 5)),
      );
    case 'HDT':
      final heading = _number(_field(f, 1));
      return heading == null ? null : ShipFix(heading: heading);
  }
  return null;
}

/// Puts AIS sentences together (a message may span several) and reads the
/// position reports and names out of them.
class AisDecoder {
  final Map<String, String> _parts = {};

  /// The report a `!..VDM` sentence completes, if any. `!..VDO` (the own
  /// transponder) and message types without a position or name give null.
  TargetReport? add(String sentence) {
    if (!sentence.startsWith('!') || sentence.length < 6) return null;
    final f = sentence.split('*').first.split(',');
    if (f[0].substring(3) != 'VDM' || f.length < 6) return null;
    final total = int.tryParse(f[1]) ?? 1, number = int.tryParse(f[2]) ?? 1;
    var payload = f[5];
    if (total > 1) {
      final key = '${f[3]}/${f[4]}';
      final before = number == 1 ? '' : _parts[key];
      if (before == null) return null;
      payload = before + payload;
      if (number < total) {
        _parts[key] = payload;
        return null;
      }
      _parts.remove(key);
    }
    return _decode(payload);
  }

  static TargetReport? _decode(String payload) {
    final bits = StringBuffer();
    for (final unit in payload.codeUnits) {
      var value = unit - 48;
      if (value > 40) value -= 8;
      if (value < 0 || value > 63) return null;
      bits.write(value.toRadixString(2).padLeft(6, '0'));
    }
    final all = bits.toString();
    int unsigned(int at, int length) => at + length <= all.length
        ? int.parse(all.substring(at, at + length), radix: 2)
        : 0;
    int signed(int at, int length) {
      final value = unsigned(at, length);
      return value >= (1 << (length - 1)) ? value - (1 << length) : value;
    }

    String text(int at, int length) {
      final out = StringBuffer();
      for (var i = at; i + 6 <= at + length; i += 6) {
        final value = unsigned(i, 6);
        out.writeCharCode(value < 32 ? value + 64 : value);
      }
      return out.toString().split('@').first.trim();
    }

    TargetReport? position(int mmsi, int lonAt, int latAt, int cogAt,
        {String? name}) {
      final lon = signed(lonAt, 28) / 600000, lat = signed(latAt, 27) / 600000;
      if (lon.abs() > 180 || lat.abs() > 90) return null;
      final cog = unsigned(cogAt, 12);
      return TargetReport(mmsi,
          lat: lat, lon: lon, cog: cog >= 3600 ? null : cog / 10, name: name);
    }

    if (all.length < 38) return null;
    final type = unsigned(0, 6), mmsi = unsigned(8, 30);
    switch (type) {
      case 1 || 2 || 3:
        return position(mmsi, 61, 89, 116);
      case 18:
        return position(mmsi, 57, 85, 112);
      case 19:
        return position(mmsi, 57, 85, 112, name: text(143, 120));
      case 5:
        return TargetReport(mmsi, name: text(112, 120));
      case 24:
        return unsigned(38, 2) == 0
            ? TargetReport(mmsi, name: text(40, 120))
            : null;
    }
    return null;
  }
}

Uint8List? _bytes(String hex) {
  if (hex.length.isOdd) return null;
  final out = Uint8List(hex.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    final value = int.tryParse(hex.substring(2 * i, 2 * i + 2), radix: 16);
    if (value == null) return null;
    out[i] = value;
  }
  return out;
}

const _metresPerSecondToKnots = 1.943844;

/// What an NMEA 2000 message (data as hex) says about the own ship.
ShipFix? shipFromPgn(int pgn, String hex) {
  final bytes = _bytes(hex);
  if (bytes == null) return null;
  final data = ByteData.sublistView(bytes);
  if (pgn == 129025 && bytes.length >= 8) {
    final lat = data.getInt32(0, Endian.little) / 1e7,
        lon = data.getInt32(4, Endian.little) / 1e7;
    return lat.abs() <= 90 && lon.abs() <= 180
        ? ShipFix(lat: lat, lon: lon)
        : null;
  }
  if (pgn == 129026 && bytes.length >= 6) {
    final cog = data.getUint16(2, Endian.little),
        sog = data.getUint16(4, Endian.little);
    return ShipFix(
      cog: cog == 0xffff ? null : cog / 1e4 * 180 / math.pi,
      sog: sog == 0xffff ? null : sog * 0.01 * _metresPerSecondToKnots,
    );
  }
  return null;
}

/// A position report of another vessel in an NMEA 2000 message (AIS class
/// A and B position reports).
TargetReport? targetFromPgn(int pgn, String hex) {
  if (pgn != 129038 && pgn != 129039) return null;
  final bytes = _bytes(hex);
  if (bytes == null || bytes.length < 16) return null;
  final data = ByteData.sublistView(bytes);
  final lon = data.getInt32(5, Endian.little) / 1e7,
      lat = data.getInt32(9, Endian.little) / 1e7;
  if (lat.abs() > 90 || lon.abs() > 180) return null;
  final cog = data.getUint16(14, Endian.little);
  return TargetReport(data.getUint32(1, Endian.little),
      lat: lat,
      lon: lon,
      cog: cog == 0xffff ? null : cog / 1e4 * 180 / math.pi);
}
