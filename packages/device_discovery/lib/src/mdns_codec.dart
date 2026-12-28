import 'dart:convert';
import 'dart:typed_data';

/// DNS-SD service type used by ZENIQ Drive.
const String kZeniqServiceLabel = '_zeniq-drive';
const String kZeniqServiceFqdn = '_zeniq-drive._tcp.local';

const int _typeA = 1;
const int _typePtr = 12;
const int _typeTxt = 16;
const int _typeSrv = 33;

/// Description of one advertised ZENIQ Drive server.
class MdnsServiceConfig {
  const MdnsServiceConfig({
    required this.name,
    required this.deviceId,
    required this.port,
    required this.fingerprint,
    required this.addresses,
    this.version = '1',
  });

  final String name;
  final String deviceId;
  final int port;
  final String fingerprint;
  final List<String> addresses;
  final String version;

  String get instanceName => '${serviceLabel(name)}.$kZeniqServiceFqdn';

  String get hostName => 'zeniq-${_safeId(deviceId)}.local';

  static String _safeId(String id) {
    final cleaned = id.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '').toLowerCase();
    if (cleaned.isEmpty) return 'computer';
    return cleaned.length > 12 ? cleaned.substring(0, 12) : cleaned;
  }

  /// DNS label safe version of the display name. The real name travels in TXT.
  static String serviceLabel(String name) {
    final ascii = name
        .replaceAll(RegExp(r'[^A-Za-z0-9 -]'), '')
        .trim()
        .replaceAll(RegExp(r'\s+'), '-');
    if (ascii.isEmpty) return 'ZENIQ-Drive';
    return ascii.length > 32 ? ascii.substring(0, 32) : ascii;
  }
}

class MdnsQuestion {
  const MdnsQuestion({
    required this.name,
    required this.type,
    required this.unicastResponse,
  });

  final String name;
  final int type;
  final bool unicastResponse;
}

class MdnsService {
  const MdnsService({
    required this.deviceId,
    required this.name,
    required this.host,
    required this.port,
    required this.addresses,
    required this.fingerprint,
    required this.version,
  });

  final String deviceId;
  final String name;
  final String host;
  final int port;
  final List<String> addresses;
  final String fingerprint;
  final String version;
}

/// Minimal DNS wire codec for the mDNS/DNS-SD records ZENIQ Drive needs.
class MdnsCodec {
  MdnsCodec._();

  static Uint8List _u16(int v) =>
      Uint8List.fromList([(v >> 8) & 0xff, v & 0xff]);
  static Uint8List _u32(int v) => Uint8List.fromList([
    (v >> 24) & 0xff,
    (v >> 16) & 0xff,
    (v >> 8) & 0xff,
    v & 0xff,
  ]);

  static void _writeName(BytesBuilder b, String fqdn) {
    final labels = fqdn.split('.').where((l) => l.isNotEmpty);
    for (final label in labels) {
      final bytes = utf8.encode(label);
      if (bytes.isEmpty || bytes.length > 63) continue;
      b.addByte(bytes.length);
      b.add(bytes);
    }
    b.addByte(0);
  }

  static void _writeRecord(
    BytesBuilder b, {
    required String name,
    required int type,
    required Uint8List rdata,
    bool cacheFlush = false,
    int ttl = 120,
  }) {
    _writeName(b, name);
    b.add(_u16(type));
    b.add(_u16(cacheFlush ? 0x8001 : 0x0001));
    b.add(_u32(ttl));
    b.add(_u16(rdata.length));
    b.add(rdata);
  }

  /// Encodes a PTR question for the ZENIQ Drive service. Sets the unicast
  /// response bit so servers answer directly to the querying socket.
  static Uint8List encodeQuery(
    String fqdn, {
    int type = _typePtr,
    bool unicastResponse = true,
  }) {
    final b = BytesBuilder(copy: false);
    b.add([0, 0]); // id
    b.add([0, 0]); // flags: standard query
    b.add([0, 1]); // qdcount
    b.add([0, 0, 0, 0, 0, 0]); // an, ns, ar counts
    _writeName(b, fqdn);
    b.add(_u16(type));
    b.add(_u16(unicastResponse ? 0x8001 : 0x0001));
    return b.toBytes();
  }

  /// Builds a complete response with PTR, SRV, TXT and A records.
  static Uint8List encodeResponse(MdnsServiceConfig config) {
    final instance = config.instanceName;
    final host = config.hostName;
    final records = <({String name, int type, Uint8List rdata, bool flush})>[];

    // PTR: service -> instance
    final ptr = BytesBuilder(copy: false);
    _writeName(ptr, instance);
    records.add((
      name: kZeniqServiceFqdn,
      type: _typePtr,
      rdata: ptr.toBytes(),
      flush: false,
    ));

    // SRV: instance -> host + port
    final srv = BytesBuilder(copy: false);
    srv.add(_u16(0)); // priority
    srv.add(_u16(0)); // weight
    srv.add(_u16(config.port));
    _writeName(srv, host);
    records.add((
      name: instance,
      type: _typeSrv,
      rdata: srv.toBytes(),
      flush: true,
    ));

    // TXT: key=value strings
    final txt = BytesBuilder(copy: false);
    final entries = <String, String>{
      'id': config.deviceId,
      'name': config.name,
      'fp': config.fingerprint,
      'v': config.version,
      'api': 'v1',
    };
    entries.forEach((key, value) {
      final bytes = utf8.encode('$key=$value');
      final trimmed = bytes.length > 255 ? bytes.sublist(0, 255) : bytes;
      txt.addByte(trimmed.length);
      txt.add(trimmed);
    });
    records.add((
      name: instance,
      type: _typeTxt,
      rdata: txt.toBytes(),
      flush: true,
    ));

    // A records for each IPv4 address.
    for (final address in config.addresses) {
      final parts = address.split('.');
      if (parts.length != 4) continue;
      final bytes = <int>[];
      var valid = true;
      for (final p in parts) {
        final v = int.tryParse(p);
        if (v == null || v < 0 || v > 255) {
          valid = false;
          break;
        }
        bytes.add(v);
      }
      if (!valid) continue;
      records.add((
        name: host,
        type: _typeA,
        rdata: Uint8List.fromList(bytes),
        flush: true,
      ));
    }

    final b = BytesBuilder(copy: false);
    b.add([0, 0]); // id
    b.add([0x84, 0x00]); // response, authoritative
    b.add([0, 0]); // qdcount
    b.add(_u16(records.length)); // ancount
    b.add([0, 0, 0, 0]); // ns, ar
    for (final r in records) {
      _writeRecord(
        b,
        name: r.name,
        type: r.type,
        rdata: r.rdata,
        cacheFlush: r.flush,
      );
    }
    return b.toBytes();
  }

  /// Decodes the questions of a DNS message. Returns an empty list for
  /// malformed data.
  static List<MdnsQuestion> decodeQuestions(Uint8List data) {
    try {
      final reader = _Reader(data);
      reader.skip(4); // id, flags
      final qd = reader.u16();
      reader.skip(4); // an, ns
      reader.skip(2); // ar
      final out = <MdnsQuestion>[];
      for (var i = 0; i < qd; i++) {
        final name = reader.name();
        final type = reader.u16();
        final cls = reader.u16();
        out.add(
          MdnsQuestion(
            name: name.toLowerCase(),
            type: type,
            unicastResponse: (cls & 0x8000) != 0,
          ),
        );
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  /// Decodes all records of a DNS response message. Returns null when the
  /// data is not a valid response.
  static List<MdnsService> decodeServices(Uint8List data) {
    try {
      final reader = _Reader(data);
      reader.skip(2); // id
      final flags = reader.u16();
      if ((flags & 0x8000) == 0) return const []; // not a response
      final qd = reader.u16();
      final an = reader.u16();
      reader.skip(4); // ns, ar
      for (var i = 0; i < qd; i++) {
        reader.name();
        reader.skip(4);
      }
      final ptrs = <String, String>{}; // instance -> instance
      final srvs = <String, ({String target, int port})>{};
      final txts = <String, Map<String, String>>{};
      final aRecords = <String, List<String>>{};

      for (var i = 0; i < an; i++) {
        final name = reader.name();
        final type = reader.u16();
        reader.u16(); // class
        reader.skip(4); // ttl
        final rdlen = reader.u16();
        final rdataStart = reader.pos;
        if (type == _typePtr) {
          final target = reader.name();
          ptrs[target] = target;
          reader.pos = rdataStart + rdlen;
        } else if (type == _typeSrv) {
          reader.skip(4); // priority, weight
          final port = reader.u16();
          final target = reader.name();
          srvs[name] = (target: target, port: port);
          reader.pos = rdataStart + rdlen;
        } else if (type == _typeTxt) {
          final end = rdataStart + rdlen;
          final values = <String, String>{};
          while (reader.pos < end) {
            final len = reader.u8();
            if (reader.pos + len > end) break;
            final text = utf8.decode(reader.bytes(len), allowMalformed: true);
            final eq = text.indexOf('=');
            if (eq > 0) {
              values[text.substring(0, eq)] = text.substring(eq + 1);
            }
            reader.pos = reader.pos.clamp(0, end);
          }
          txts[name] = values;
          reader.pos = end;
        } else if (type == _typeA) {
          if (rdlen == 4) {
            final addr = reader.bytes(4).join('.');
            aRecords.putIfAbsent(name, () => []).add(addr);
          }
          reader.pos = rdataStart + rdlen;
        } else {
          reader.pos = rdataStart + rdlen;
        }
        if (reader.pos > data.length) return const [];
      }

      final out = <MdnsService>[];
      for (final instance in ptrs.keys) {
        final srv = srvs[instance];
        final txt = txts[instance];
        if (srv == null || txt == null) continue;
        final id = txt['id'] ?? '';
        final fp = txt['fp'] ?? '';
        if (id.isEmpty || fp.isEmpty) continue;
        out.add(
          MdnsService(
            deviceId: id,
            name: txt['name'] ?? instance.split('.').first,
            host: srv.target,
            port: srv.port,
            addresses: List<String>.of(aRecords[srv.target] ?? const []),
            fingerprint: fp,
            version: txt['v'] ?? '1',
          ),
        );
      }
      // Also accept responses that omit PTR but contain SRV+TXT.
      if (out.isEmpty) {
        for (final instance in srvs.keys) {
          final srv = srvs[instance]!;
          final txt = txts[instance];
          if (txt == null) continue;
          final id = txt['id'] ?? '';
          final fp = txt['fp'] ?? '';
          if (id.isEmpty || fp.isEmpty) continue;
          out.add(
            MdnsService(
              deviceId: id,
              name: txt['name'] ?? instance.split('.').first,
              host: srv.target,
              port: srv.port,
              addresses: List<String>.of(aRecords[srv.target] ?? const []),
              fingerprint: fp,
              version: txt['v'] ?? '1',
            ),
          );
        }
      }
      return out;
    } catch (_) {
      return const [];
    }
  }
}

class _Reader {
  _Reader(this.data);
  final Uint8List data;
  int pos = 0;

  int u8() {
    if (pos >= data.length) throw RangeError('DNS message truncated');
    return data[pos++];
  }

  int u16() {
    final hi = u8();
    final lo = u8();
    return (hi << 8) | lo;
  }

  void skip(int count) {
    if (pos + count > data.length) throw RangeError('DNS message truncated');
    pos += count;
  }

  Uint8List bytes(int count) {
    if (pos + count > data.length) throw RangeError('DNS message truncated');
    final out = Uint8List.sublistView(data, pos, pos + count);
    pos += count;
    return out;
  }

  String name() {
    final labels = <String>[];
    var cursor = pos;
    var jumped = false;
    var guard = 0;
    while (true) {
      if (guard++ > 128) throw const FormatException('DNS name loop');
      if (cursor >= data.length) throw RangeError('DNS name truncated');
      final len = data[cursor];
      if (len == 0) {
        cursor++;
        break;
      }
      if ((len & 0xC0) == 0xC0) {
        if (cursor + 1 >= data.length)
          throw RangeError('DNS pointer truncated');
        final pointer = ((len & 0x3F) << 8) | data[cursor + 1];
        if (!jumped) pos = cursor + 2;
        jumped = true;
        cursor = pointer;
        continue;
      }
      cursor++;
      if (cursor + len > data.length) throw RangeError('DNS label truncated');
      labels.add(
        utf8.decode(data.sublist(cursor, cursor + len), allowMalformed: true),
      );
      cursor += len;
    }
    if (!jumped) pos = cursor;
    return labels.join('.');
  }
}
