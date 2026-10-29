/// One of the account's devices, as listed in More → Your devices (ADR-007).
class DeviceInfo {
  const DeviceInfo({
    required this.id,
    required this.name,
    required this.active,
    required this.thisDevice,
    this.publicKey = '',
    this.kind = 'app',
    this.addedAt,
    this.lastUsedAt,
  });

  final String id;
  final String name;
  final bool active;
  final bool thisDevice;

  /// The device's key as the server lists it (base64).
  final String publicKey;

  /// app | browser | browser-temporary (ADR-008).
  final String kind;
  final DateTime? addedAt;
  final DateTime? lastUsedAt;

  /// Unused for 180 days: "Still yours?".
  bool staleAt(DateTime now) {
    final seen = lastUsedAt ?? addedAt;
    return active &&
        !thisDevice &&
        seen != null &&
        now.difference(seen) >= const Duration(days: 180);
  }

  factory DeviceInfo.fromJson(Map<String, dynamic> j) => DeviceInfo(
        id: j['id'] as String,
        name: (j['device_name'] ?? '') as String,
        active: j['status'] == 'active',
        thisDevice: j['this_device'] == true,
        publicKey: (j['device_public_key'] ?? '') as String,
        kind: (j['kind'] ?? 'app') as String,
        addedAt: DateTime.tryParse((j['created_at'] ?? '') as String),
        lastUsedAt: DateTime.tryParse((j['last_seen_at'] ?? '') as String),
      );
}

/// The device list as signed by the user's own devices (ADR-007 Part 2).
class DeviceApprovals {
  const DeviceApprovals({required this.verified, this.approved = const {}});

  /// False if the list's signature was wrong or it went back to an older
  /// version: then no other device counts as approved.
  final bool verified;

  /// Approved device ID → its key (base64).
  final Map<String, String> approved;

  bool approves(DeviceInfo d) =>
      verified && approved[d.id] != null && approved[d.id] == d.publicKey;
}

/// The new device's side of a link (ADR-007 Part 3).
class LinkStart {
  const LinkStart({
    required this.sessionId,
    required this.deviceId,
    required this.typedCode,
    required this.qrData,
    required this.matchCode,
    required this.expiresAt,
  });

  final String sessionId;
  final String deviceId;

  /// For a phone without a camera, e.g. "K7QF-2M9D".
  final String typedCode;

  /// What the QR code carries: the session and this device's key.
  final String qrData;

  /// The 6 digits both screens must show.
  final String matchCode;
  final DateTime expiresAt;
}

/// A device asking to be linked, as the trusted phone sees it.
class LinkRequest {
  const LinkRequest({
    required this.sessionId,
    required this.deviceId,
    required this.deviceName,
    required this.devicePublicKey,
    required this.matchCode,
  });

  final String sessionId;
  final String deviceId;
  final String deviceName;
  final String devicePublicKey;
  final String matchCode;
}
