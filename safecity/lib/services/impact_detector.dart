/// Phone-motion heuristic, not a clinically or automotive validated detector.
/// Input is gravity-free acceleration in g; time is a monotonic elapsed clock.
class ImpactDetector {
  static const thresholdsG = [4.0, 3.0, 2.2];
  static const cooldown = Duration(seconds: 60);
  static const confirmationWindow = Duration(milliseconds: 150);

  Duration? _previousHigh;
  Duration? _lastTrigger;
  int? _previousSensitivity;

  void resetCandidate() {
    _previousHigh = null;
    _previousSensitivity = null;
  }

  /// Requires two consecutive above-threshold readings. Low/invalid readings
  /// or a sensitivity change discard an unconfirmed candidate.
  bool observe(double g, Duration time, int sensitivity) {
    if (sensitivity < 0 || sensitivity >= thresholdsG.length ||
        !g.isFinite || g < 0 || g < thresholdsG[sensitivity]) {
      resetCandidate();
      return false;
    }
    if (_lastTrigger != null && time - _lastTrigger! < cooldown) {
      resetCandidate();
      return false;
    }
    final previous = _previousHigh;
    final confirmed = previous != null &&
        _previousSensitivity == sensitivity &&
        time > previous && time - previous <= confirmationWindow;
    if (confirmed) {
      _lastTrigger = time;
      resetCandidate();
      return true;
    }
    _previousHigh = time;
    _previousSensitivity = sensitivity;
    return false;
  }
}
