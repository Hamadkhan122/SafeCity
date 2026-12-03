/// Shared, side-effect-free profile validation and report statistics.
class ProfileValidation {
  ProfileValidation._();

  static String? name(String? value) {
    final text = (value ?? '').trim();
    if (text.length < 3) return 'Enter at least 3 characters';
    if (text.length > 100) return 'Use at most 100 characters';
    return null;
  }

  static String? phone(String? value, {bool required = false}) {
    final text = (value ?? '').trim();
    if (text.isEmpty) return required ? 'Enter a phone number' : null;
    final digits = text.replaceAll(RegExp(r'\D'), '');
    if (!RegExp(r'^\+?[0-9\-\s]+$').hasMatch(text) ||
        digits.length < 7 ||
        digits.length > 15) {
      return 'Enter a valid phone number (7–15 digits)';
    }
    return null;
  }

  static String? contactName(
    String? value,
    String phone, {
    bool existingContact = false,
  }) {
    final text = (value ?? '').trim();
    if (text.isEmpty && phone.trim().isEmpty && !existingContact) return null;
    return name(text);
  }

  static String? contactPhone(
    String? value,
    String name, {
    bool existingContact = false,
  }) {
    return phone(value, required: existingContact || name.trim().isNotEmpty);
  }
}

class ProfileReportStats {
  final int total;
  final int verified;
  final int partial;
  final int rejected;
  final int other;

  const ProfileReportStats({
    required this.total,
    required this.verified,
    required this.partial,
    required this.rejected,
    required this.other,
  });

  factory ProfileReportStats.fromStatuses(Iterable<Object?> statuses) {
    var total = 0, verified = 0, partial = 0, rejected = 0, other = 0;
    for (final status in statuses) {
      total++;
      switch (status?.toString().trim().toLowerCase()) {
        case 'verified':
          verified++;
          break;
        case 'partially verified':
          partial++;
          break;
        case 'suspicious':
        case 'rejected':
          rejected++;
          break;
        default:
          other++;
      }
    }
    return ProfileReportStats(
      total: total,
      verified: verified,
      partial: partial,
      rejected: rejected,
      other: other,
    );
  }
}
