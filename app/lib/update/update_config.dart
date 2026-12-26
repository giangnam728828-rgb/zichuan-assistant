/// In-app update endpoints for the branded 知川助手 repository.
/// Automatic network checks are off by default; a release feed or mirror must
/// be explicitly configured at build time.
///
/// Build-time overrides:
/// - `--dart-define=DSH_BETA_CHANNEL_TOKEN=...` and
///   `--dart-define=DSH_BETA_CHANNEL_ORIGIN=https://example.com` enable a beta feed;
/// - `--dart-define=DSH_UPDATE_MIRROR=https://example.com` adds a release mirror;
/// - `--dart-define=DSH_UPDATE_FEED=https://example.com/update.json` selects a manifest;
/// - `--dart-define=DSH_UPDATE_MIRRORS=https://a.example/,https://b.example/`
///   adds explicitly configured GitHub accelerators.
library;

/// GitHub repository the releases live in.
const updateRepo = 'giangnam728828-rgb/zichuan-assistant';

/// `releases/latest` of the REST API: tag, notes, assets with sizes and
/// SHA-256 digests. Unauthenticated: 60 requests per hour per IP.
final githubLatestApi = Uri.parse('https://api.github.com/repos/$updateRepo/releases/latest');

/// The latest release's page, for "open in browser".
final githubReleasesPage = Uri.parse('https://github.com/$updateRepo/releases/latest');

/// Whether [host] names the local loopback interface (`localhost`, `127.x.x.x`,
/// `::1`). Plain HTTP is allowed only for these in tests; never for a remote host.
bool isLoopbackHost(String host) {
  final h = host.toLowerCase();
  if (h == 'localhost' || h == '::1' || h == '[::1]') return true;
  if (!RegExp(r'^127\.\d{1,3}\.\d{1,3}\.\d{1,3}$').hasMatch(h)) return false;
  return h.split('.').skip(1).every((octet) {
    final value = int.tryParse(octet);
    return value != null && value >= 0 && value <= 255 && (octet == '0' || !octet.startsWith('0'));
  });
}

/// Shared URL policy for manifests, release assets, checksum files and downloads:
/// HTTPS everywhere (plain HTTP only on loopback), a non-empty host, and no
/// embedded `user:pass` credentials. [page] links are web pages, not downloads,
/// and are not subject to this rule.
bool isSafeUpdateUrl(Uri? url) {
  if (url == null || url.host.isEmpty || url.userInfo.isNotEmpty) return false;
  if (url.scheme == 'https') return true;
  return url.scheme == 'http' && isLoopbackHost(url.host);
}

/// A file attached to the latest release. github.com redirects to the asset
/// CDN; not rate limited like the API and reachable through download mirrors.
Uri githubLatestAsset(String name) =>
    Uri.parse('https://github.com/$updateRepo/releases/latest/download/${Uri.encodeComponent(name)}');

/// A file attached to the release tagged [tag].
Uri githubReleaseAsset(String tag, String name) => Uri.parse(
  'https://github.com/$updateRepo/releases/download/${Uri.encodeComponent(tag)}/${Uri.encodeComponent(name)}',
);

/// Optional DSH beta-channel origin, used only by explicitly configured builds.
const updateMirrorOrigin = 'https://go.dshtui.com';

/// Legacy DSH release mirror for explicit builds and compatibility tests. The
/// branded app does not use it by default.
const updateDownloadOrigin = 'https://dl.dshtui.com';

/// The beta channel: `<origin>/beta/update.json` and `<origin>/beta/<version>/<file>`,
/// both behind `Authorization: Bearer <token>`. The token is compiled into beta
/// builds; it only ever goes to [origin] over HTTPS, under `/beta/` (dart:io
/// also drops it on a redirect to another origin).
class UpdateChannel {
  UpdateChannel._(this.origin, this.token);

  /// Null when [token] is empty or [origin] isn't an HTTPS origin (plain HTTP
  /// only for a loopback test server).
  static UpdateChannel? tryCreate({required String token, String origin = updateMirrorOrigin}) {
    final t = token.trim();
    final uri = Uri.tryParse(origin.trim().replaceFirst(RegExp(r'/+$'), ''));
    if (t.isEmpty ||
        uri == null ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (uri.path.isNotEmpty && uri.path != '/')) {
      return null;
    }
    if (uri.scheme != 'https' && !(uri.scheme == 'http' && isLoopbackHost(uri.host))) return null;
    return UpdateChannel._(uri.replace(path: ''), t);
  }

  final Uri origin;
  final String token;

  static const endpointId = 'beta';

  Uri get manifest => origin.replace(path: '/beta/$updateManifestName');

  /// Whether [url] is one of the channel's files, i.e. may carry the token.
  bool covers(Uri url) =>
      url.scheme == origin.scheme &&
      url.host == origin.host &&
      url.port == origin.port &&
      url.userInfo.isEmpty &&
      url.path.startsWith('/beta/') &&
      !url.path.contains('/../');

  Map<String, String> get headers => {'authorization': 'Bearer $token'};

  @override
  String toString() => 'UpdateChannel <$origin>';
}

/// A way to reach github.com release files. [prefix] null is GitHub itself;
/// otherwise a "prefix + full URL" accelerator (`https://ghfast.top/https://github.com/…`).
/// With [releases] it is a copy of the release files instead:
/// `…/releases/download/v<version>/<file>` → `<releases><version>/<file>`.
class UpdateMirror {
  const UpdateMirror({required this.id, required this.label, this.prefix, this.releases});

  final String id;

  /// Shown under the download progress ("经由 ghfast.top").
  final String label;
  final String? prefix;

  /// Base URL of a self-hosted copy of tagged release files, ending in `/`.
  final String? releases;

  static const github = UpdateMirror(id: 'github', label: 'GitHub');

  /// The app's own mirror at [origin] (default [updateDownloadOrigin]).
  static UpdateMirror selfHosted([String origin = updateDownloadOrigin]) {
    final base = origin.endsWith('/') ? origin.substring(0, origin.length - 1) : origin;
    return UpdateMirror(id: 'dshgo', label: Uri.tryParse(base)?.host ?? base, releases: '$base/download/');
  }

  /// Rewrites a github.com URL to go through this mirror. URLs on other hosts
  /// (a self-hosted CDN) are not touched: the result is null. A copy of the
  /// release files only has tagged releases' files (not `releases/latest`).
  Uri? rewrite(Uri url) {
    if (url.host != 'github.com') return null;
    if (releases case final base?) {
      final segments = url.pathSegments;
      final repo = updateRepo.split('/');
      final tagged =
          segments.length == 6 &&
          segments[0] == repo[0] &&
          segments[1] == repo[1] &&
          segments[2] == 'releases' &&
          segments[3] == 'download' &&
          segments[4].startsWith('v') &&
          segments[4].length > 1;
      if (!tagged) return null;
      return Uri.parse('$base${Uri.encodeComponent(segments[4].substring(1))}/${Uri.encodeComponent(segments[5])}');
    }
    if (prefix == null) return url;
    return Uri.parse('$prefix$url');
  }
}

/// Public GitHub accelerators available only to explicitly configured sources.
const publicMirrors = [
  UpdateMirror(id: 'ghfast', label: 'ghfast.top', prefix: 'https://ghfast.top/'),
  UpdateMirror(id: 'gh-proxy', label: 'gh-proxy.com', prefix: 'https://gh-proxy.com/'),
];

const _unset = '\u0000';
const _mirrorDefine = String.fromEnvironment('DSH_UPDATE_MIRROR', defaultValue: '');
const _feedDefine = String.fromEnvironment('DSH_UPDATE_FEED', defaultValue: _unset);
const _mirrorsDefine = String.fromEnvironment('DSH_UPDATE_MIRRORS', defaultValue: _unset);
const _betaTokenDefine = String.fromEnvironment('DSH_BETA_CHANNEL_TOKEN');
const _betaOriginDefine = String.fromEnvironment('DSH_BETA_CHANNEL_ORIGIN', defaultValue: '');

/// The configuration the app ships with (see the library comment for overrides).
UpdateSources defaultUpdateSources() => buildUpdateSources(
  mirror: _mirrorDefine,
  feed: _feedDefine == _unset ? null : _feedDefine,
  accelerators: _mirrorsDefine == _unset ? '' : _mirrorsDefine,
  channelToken: _betaTokenDefine,
  channelOrigin: _betaOriginDefine,
  includeGithubMirror: false,
  useGithubApi: false,
);

/// [defaultUpdateSources] from the defines' values: [mirror] is the origin of
/// a copy of the release files ('' = none); [feed] another manifest to ask
/// (null = the mirror's, '' = none); [accelerators] a comma list replacing
/// [publicMirrors] (null = keep them); [channelToken] turns on the beta
/// channel at [channelOrigin] ('' = off).
UpdateSources buildUpdateSources({
  String mirror = updateDownloadOrigin,
  String? feed,
  String? accelerators,
  String channelToken = '',
  String channelOrigin = updateMirrorOrigin,
  bool includeGithubMirror = true,
  bool useGithubApi = true,
}) {
  final origin = mirror.trim().replaceFirst(RegExp(r'/+$'), '');
  final own = origin.isEmpty ? null : UpdateMirror.selfHosted(origin);
  final public = accelerators == null
      ? publicMirrors
      : [
          for (final (i, prefix) in accelerators.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).indexed)
            UpdateMirror(id: 'custom$i', label: Uri.tryParse(prefix)?.host ?? prefix, prefix: prefix),
        ];
  final feedUrl = feed ?? (origin.isEmpty ? '' : '$origin/$updateManifestName');
  return UpdateSources(
    channel: UpdateChannel.tryCreate(token: channelToken, origin: channelOrigin),
    feed: feedUrl.isEmpty ? null : Uri.tryParse(feedUrl),
    useGithubApi: useGithubApi,
    mirrors: [?own, if (includeGithubMirror) UpdateMirror.github, ...public],
  );
}

/// How a metadata endpoint answers.
enum EndpointKind {
  /// GitHub REST `releases/latest` JSON.
  githubApi,

  /// An `update.json` manifest (release asset or self-hosted feed).
  manifest,
}

/// One place to ask "what is the latest release?".
class UpdateEndpoint {
  const UpdateEndpoint({
    required this.id,
    required this.kind,
    required this.url,
    required this.mirrorId,
    this.headers = const {},
  });

  /// Stable id, remembered when it works so the next check starts there.
  final String id;
  final EndpointKind kind;
  final Uri url;

  /// Mirror the endpoint goes through; downloads prefer the same one.
  final String? mirrorId;

  /// Sent with the request (the beta channel's token). Never printed.
  final Map<String, String> headers;

  @override
  String toString() => '$id <$url>';
}

/// The ordered list of update sources.
///
/// Metadata: the beta channel (beta builds only; always asked first, since a
/// GitHub release can lag behind it) → our `update.json` → `update.json` on
/// the latest release through each GitHub mirror, GitHub first → GitHub API.
/// Downloads: the asset's own URL (the channel's, with its token, when the
/// channel answered), then each mirror in order, our copy first. Apart from
/// the channel and the API, whatever worked last time moves to the front, so
/// a phone that can't reach one source stops waiting on it every time. The
/// API stays last even then: anonymous calls get 60 an hour per IP, shared
/// IPs often find them spent, and its answer carries no delta patches.
class UpdateSources {
  const UpdateSources({this.channel, this.feed, this.useGithubApi = true, this.mirrors = const [UpdateMirror.github]});

  final UpdateChannel? channel;
  final Uri? feed;
  final bool useGithubApi;
  final List<UpdateMirror> mirrors;

  List<UpdateEndpoint> metadataEndpoints({String? preferred}) {
    final manifests = [
      if (feed case final feed?) UpdateEndpoint(id: 'feed', kind: EndpointKind.manifest, url: feed, mirrorId: null),
      for (final mirror in mirrors)
        if (mirror.rewrite(githubLatestAsset(updateManifestName)) case final url?)
          UpdateEndpoint(id: 'manifest:${mirror.id}', kind: EndpointKind.manifest, url: url, mirrorId: mirror.id),
    ];
    return [
      if (channel case final channel?)
        UpdateEndpoint(
          id: UpdateChannel.endpointId,
          kind: EndpointKind.manifest,
          url: channel.manifest,
          mirrorId: null,
          headers: channel.headers,
        ),
      ..._preferFirst(manifests, (e) => e.id == preferred),
      if (useGithubApi)
        UpdateEndpoint(id: 'api', kind: EndpointKind.githubApi, url: githubLatestApi, mirrorId: UpdateMirror.github.id),
    ];
  }

  /// Where to download [urls] from (the asset's own URL first, then any
  /// fallbacks), expanded through the mirrors with [preferredMirror] first.
  /// Non-GitHub URLs are used as they are; the beta channel's carry its token.
  List<DownloadUrl> downloadUrls(List<Uri> urls, {String? preferredMirror}) {
    final ordered = _preferFirst(mirrors, (m) => m.id == preferredMirror);
    final seen = <Uri>{};
    final out = <DownloadUrl>[];
    for (final url in urls) {
      if (!isSafeUpdateUrl(url)) continue;
      if (url.host != 'github.com') {
        if (seen.add(url)) {
          final channel = this.channel;
          final headers = channel != null && channel.covers(url) ? channel.headers : const <String, String>{};
          out.add(DownloadUrl(url, mirrorId: null, label: url.host, headers: headers));
        }
        continue;
      }
      for (final mirror in ordered) {
        final rewritten = mirror.rewrite(url);
        if (rewritten != null && isSafeUpdateUrl(rewritten) && seen.add(rewritten)) {
          out.add(DownloadUrl(rewritten, mirrorId: mirror.id, label: mirror.label));
        }
      }
    }
    return out;
  }

  static List<T> _preferFirst<T>(List<T> list, bool Function(T) test) {
    final i = list.indexWhere(test);
    if (i <= 0) return List.of(list);
    return [list[i], ...list.sublist(0, i), ...list.sublist(i + 1)];
  }
}

/// One candidate URL for a file download.
class DownloadUrl {
  const DownloadUrl(this.url, {required this.mirrorId, required this.label, this.headers = const {}});

  final Uri url;
  final String? mirrorId;
  final String label;

  /// Sent with every request for it (the beta channel's token). Never printed.
  final Map<String, String> headers;

  @override
  String toString() => url.toString();
}

/// Release asset names (docs/release.md and android.yml).
const updateManifestName = 'update.json';
const checksumsName = 'SHA256SUMS';
const checksumsTxtName = 'SHA256SUMS.txt';
