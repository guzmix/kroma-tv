class AppConstants {
  static const String appName = 'KromaTV';
  static const String appTagline = 'Ultra-Quality IPTV & Vertical EPG';
  static const String appVersion = String.fromEnvironment(
    'KROMA_APP_VERSION',
    defaultValue: '1.10.10',
  );

  // Public GitHub repository for OTA Releases (source code only, never playlists/secrets)
  static const String githubOwner = 'guzmix';
  static const String githubRepo = 'kroma-tv';
  static String get githubLatestManifestUrl =>
      'https://github.com/$githubOwner/$githubRepo/releases/latest/download/latest.json';
  static String get githubReleasesApiUrl =>
      'https://api.github.com/repos/$githubOwner/$githubRepo/releases/latest';
  static String get githubReleasesPageUrl =>
      'https://github.com/$githubOwner/$githubRepo/releases/latest';

  // Verified public legal Spanish TV playlist & XMLTV EPG for quick onboarding test
  static const String publicTestPlaylistName = 'TDT / TV Pública España (Prueba)';
  static const String publicTestM3uUrl =
      'https://iptv-org.github.io/iptv/countries/es.m3u';
  static const String publicTestEpgUrl =
      'https://raw.githubusercontent.com/davidmuma/EPG_dobleM/master/guiatv.xml.gz';

  // Widely accepted IPTV User-Agent
  static const String defaultUserAgent = 'VLC/3.0.21 LibVLC/3.0.21';

  // Special virtual group keys (Live TV)
  static const String groupFavorites = '__favorites__';
  static const String groupRecents = '__recents__';
  static const String groupAll = '__all__';

  // Special virtual group keys (VOD Movies & Series)
  static const String vodGroupFavorites = '__vod_favorites__';
  static const String vodGroupContinue = '__vod_continue__';
  static const String vodGroupTopRated = '__vod_top_rated__';
  static const String vodGroupAll = '__vod_all__';

  // Network timeouts
  static const Duration playlistFetchTimeout = Duration(seconds: 45);
  static const Duration epgFetchTimeout = Duration(seconds: 90);
}
