/// Phone normalization for SMS only. No phone OTP or account discovery.
class SosPhoneContactService {
  SosPhoneContactService._();

  /// Pakistan local mobile numbers plus explicit international E.164 numbers.
  /// Do not compare last digits or guess the country of an ambiguous number.
  static String? normalize(String value) {
    var number = value.trim().replaceAll(RegExp(r'[\s().-]'), '');
    if (RegExp(r'^03\d{9}$').hasMatch(number)) {
      number = '+92${number.substring(1)}';
    } else if (RegExp(r'^923\d{9}$').hasMatch(number)) {
      number = '+$number';
    } else if (number.startsWith('00')) {
      number = '+${number.substring(2)}';
    }
    return RegExp(r'^\+[1-9]\d{7,14}$').hasMatch(number) ? number : null;
  }
}
