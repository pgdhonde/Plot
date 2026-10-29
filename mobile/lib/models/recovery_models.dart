/// How many of the user's backup codes are left (ADR-006). The codes
/// themselves are never stored, here or on the server.
class BackupCodeStatus {
  const BackupCodeStatus({
    required this.total,
    required this.unused,
    this.createdAt,
  });

  final int total;
  final int unused;
  final DateTime? createdAt;

  /// No Emergency Kit yet (or every code used up).
  bool get none => unused == 0;

  /// Time to make new codes.
  bool get runningLow => unused > 0 && unused <= 3;

  factory BackupCodeStatus.fromJson(Map<String, dynamic> j) => BackupCodeStatus(
        total: j['total'] as int,
        unused: j['unused'] as int,
        createdAt: DateTime.tryParse((j['created_at'] ?? '') as String),
      );
}

/// Recovering on a new device: a code was sent to the email, and one to the
/// mobile unless SMS is switched off (then [mobileHint] is null).
class RecoveryStart {
  const RecoveryStart({
    required this.recoveryId,
    required this.emailHint,
    this.mobileHint,
  });

  final String recoveryId;
  final String emailHint; // "pg…@gmail.com"
  final String? mobileHint; // "…0000"

  bool get needsSmsCode => mobileHint != null;

  factory RecoveryStart.fromJson(Map<String, dynamic> j) => RecoveryStart(
        recoveryId: j['recovery_id'] as String,
        emailHint: (j['email_hint'] ?? '') as String,
        mobileHint: j['mobile_hint'] as String?,
      );
}

/// The keys are on this device, but the server hasn't recorded it yet
/// (network trouble). The details can already be read; retry to finish.
class DeviceEnrolmentPending implements Exception {
  const DeviceEnrolmentPending(this.cause);
  final Object cause;

  @override
  String toString() => 'DeviceEnrolmentPending($cause)';
}
