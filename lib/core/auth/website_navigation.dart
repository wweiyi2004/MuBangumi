bool isBangumiWebsiteNavigation(Uri uri) {
  if (uri.scheme != 'https' || uri.port != 443 || uri.userInfo.isNotEmpty) {
    return false;
  }
  final host = uri.host.toLowerCase();
  return const ['bgm.tv', 'bangumi.tv', 'chii.in'].contains(host);
}

bool isTurnstileNavigation(Uri uri) =>
    isBangumiWebsiteNavigation(uri) ||
    (uri.scheme == 'https' &&
        const ['next.bgm.tv', 'challenges.cloudflare.com'].contains(uri.host) &&
        uri.port == 443 &&
        uri.userInfo.isEmpty) ||
    (uri.scheme == 'about' && const ['blank', 'srcdoc'].contains(uri.path));
