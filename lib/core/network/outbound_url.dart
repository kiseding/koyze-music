import 'dart:io';

/// Enforces HTTPS for dynamically constructed outbound HTTP URLs.
String normalizeOutboundUrl(String value) {
  final uri = Uri.tryParse(value);
  if (uri?.scheme == 'http' && uri!.host.isNotEmpty) {
    return uri.replace(scheme: 'https').toString();
  }
  return value;
}

/// Leaves audio media URLs on their original scheme.
///
/// Source scripts may issue signed HTTP-only CDN URLs. iOS permits those URLs
/// for media through `NSAllowsArbitraryLoadsForMedia`; upgrading them to HTTPS
/// changes the origin and commonly invalidates the request.
String normalizeMediaUrl(String value) => value.trim();

/// Validates a user-configured remote service endpoint under strict ATS.
String validateHttpsServiceUrl(String value) => _validateServiceUrl(value);

String validateSyncServiceUrl(String value) =>
    _validateServiceUrl(value, allowLocalHttp: true);

String _validateServiceUrl(String value, {bool allowLocalHttp = false}) {
  final trimmed = value.trim();
  final uri = Uri.tryParse(trimmed);
  if (uri == null ||
      uri.host.isEmpty ||
      uri.host.contains('%') ||
      (uri.hasPort && (uri.port < 1 || uri.port > 65535)) ||
      (uri.scheme != 'https' &&
          !(allowLocalHttp &&
              uri.scheme == 'http' &&
              isPrivateOrLoopbackHost(uri.host)))) {
    throw ArgumentError.value(
      value,
      'url',
      'Server URL must be an absolute HTTPS URL',
    );
  }
  if (uri.userInfo.isNotEmpty) {
    throw ArgumentError.value(
      value,
      'url',
      'Server URL must not contain credentials',
    );
  }
  if (uri.hasQuery || uri.hasFragment) {
    throw ArgumentError.value(
      value,
      'url',
      'Server URL must not contain a query or fragment',
    );
  }
  final normalizedPath = uri.path.replaceAll(RegExp(r'/+$'), '');
  return uri.replace(path: normalizedPath).toString();
}

bool isPrivateOrLoopbackHost(String host) {
  final lower = host.trim().toLowerCase().replaceAll(RegExp(r'^\[|\]$'), '');
  if (lower == 'localhost' || lower == '::1') return true;
  if (lower.endsWith('.local') || lower.endsWith('.lan')) return true;
  final addr = InternetAddress.tryParse(lower);
  if (addr == null) return false;
  if (addr.isLoopback || addr.isLinkLocal) return true;
  final bytes = addr.rawAddress;
  if (addr.type == InternetAddressType.IPv4) {
    final a = bytes[0];
    final b = bytes[1];
    return a == 10 ||
        (a == 172 && b >= 16 && b <= 31) ||
        (a == 192 && b == 168) ||
        (a == 100 && b >= 64 && b <= 127);
  }
  return addr.type == InternetAddressType.IPv6 && (bytes[0] & 0xfe) == 0xfc;
}
