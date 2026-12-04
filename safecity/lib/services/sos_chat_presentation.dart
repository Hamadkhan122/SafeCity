/// Pure presentation helpers. These do not write to Firebase or send SMS.
class SosChatPresentation {
  SosChatPresentation._();

  static (double, double)? coordinates(Object? lat, Object? lng) {
    if (lat is! num ||
        lng is! num ||
        !lat.isFinite ||
        !lng.isFinite ||
        lat < -90 ||
        lat > 90 ||
        lng < -180 ||
        lng > 180) {
      return null;
    }
    return (lat.toDouble(), lng.toDouble());
  }

  static String locationAge(DateTime? timestamp, DateTime now) {
    if (timestamp == null || timestamp.isAfter(now)) {
      return 'Update time unavailable';
    }
    final age = now.difference(timestamp);
    if (age.inSeconds < 60) return 'Shared just now';
    if (age.inMinutes < 60) return 'Shared ${age.inMinutes} min ago';
    if (age.inHours < 24) return 'Shared ${age.inHours} h ago';
    return 'Shared ${age.inDays} d ago';
  }

  static bool sameDay(DateTime? a, DateTime? b) =>
      a != null &&
      b != null &&
      a.year == b.year &&
      a.month == b.month &&
      a.day == b.day;

  static bool shouldClearDraft(
    String original,
    String submitted,
    String current,
  ) => original.trim() == submitted.trim() && current == original;

  static List<String> replies({required bool owner, required int language}) {
    const ownerReplies = [
      ['Please call me', 'Send help to my location', "I'm hiding, can't talk"],
      [
        'Mujhe call karo',
        'Meri location par madad bhejo',
        'Main chhup kar hun, baat nahi ho sakti',
      ],
      [
        'مجھے کال کرو',
        'میری لوکیشن پر مدد بھیجو',
        'میں چھپ کر ہوں، بات نہیں ہو سکتی',
      ],
    ];
    const contactReplies = [
      ['On my way', 'Calling you now', "I've called 15 / 1122"],
      [
        'Hum aa rahe hain',
        'Abhi call kar rahe hain',
        '15 / 1122 ko call kar di',
      ],
      ['ہم آ رہے ہیں', 'ابھی کال کر رہے ہیں', '15 / 1122 کو کال کر دی'],
    ];
    return (owner ? ownerReplies : contactReplies)[language
        .clamp(0, 2)
        .toInt()];
  }
}
