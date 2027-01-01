class AppVersion {
  static String current = '1.5.0';

  static String get userAgent =>
      'MRecorder/$current (https://github.com/M0ries/MRecorder)';

  static String get webDavUserAgent =>
      'MRecorder/$current (Flutter; https://github.com/M0ries/MRecorder)';
}
