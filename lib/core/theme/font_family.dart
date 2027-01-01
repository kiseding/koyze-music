import 'dart:typed_data';

/// Flutter registers a private alias. GDI and Pango need the actual family
/// from the OpenType name table, not the filename or the PostScript name.
String? nativeFontFamily(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  final size = bytes.length;
  if (size < 12) return null;
  // Single-font sfnt signatures: TrueType, OTTO (CFF) and Apple TrueType.
  const signatures = {0x00010000, 0x4f54544f, 0x74727565};
  if (!signatures.contains(data.getUint32(0))) return null;
  final count = data.getUint16(4);
  if (count == 0 || 12 + count * 16 > size) return null;
  int? name;
  var end = 0;
  var hasCmap = false, hasHead = false, hasOutlines = false;
  for (var i = 0; i < count; i++) {
    final entry = 12 + i * 16;
    final offset = data.getUint32(entry + 8);
    final length = data.getUint32(entry + 12);
    if (offset + length > size) return null;
    final tag = String.fromCharCodes(bytes, entry, entry + 4);
    if (tag == 'head' && length >= 54) hasHead = true;
    if (tag == 'cmap' && length >= 4) hasCmap = true;
    if (tag == 'glyf' || tag == 'CFF ' || tag == 'CFF2') hasOutlines = true;
    if (tag == 'name') {
      name = offset;
      end = offset + length;
    }
  }
  if (!hasHead || !hasCmap || !hasOutlines || name == null || name + 6 > end) {
    return null;
  }
  final entries = data.getUint16(name + 2);
  final strings = name + data.getUint16(name + 4);
  if (name + 6 + entries * 12 > strings || strings > end) return null;
  String? fallback;
  for (var i = 0; i < entries; i++) {
    final record = name + 6 + i * 12;
    final platform = data.getUint16(record);
    final id = data.getUint16(record + 6);
    if ((platform != 3 && platform != 0) || id != 1) continue;
    final length = data.getUint16(record + 8);
    final start = strings + data.getUint16(record + 10);
    if (length == 0 || length.isOdd || length > 512 || start + length > end) {
      continue;
    }
    final family = String.fromCharCodes([
      for (var j = start; j < start + length; j += 2) data.getUint16(j),
    ]).trim();
    if (family.isEmpty || family.contains(RegExp(r'[\x00-\x1f]'))) continue;
    if (platform == 3 && data.getUint16(record + 4) == 0x409) return family;
    fallback ??= family;
  }
  return fallback;
}
