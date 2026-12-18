import 'package:url_launcher/url_launcher.dart';

/// The support email shown on the Support screen ("Or email us: ...").
/// Replace this ONE value with the real address. While it still equals the
/// placeholder, the email line is hidden.
const kSupportEmail = 'thebullyleague.help@gmail.com';

/// True once [kSupportEmail] holds a real address.
bool get hasSupportEmail => kSupportEmail.contains('@');

/// The website's combined Terms of Service + Privacy Policy page. The
/// fragments jump to each half when the page has those anchors and are
/// harmless (the page opens at the top) when it does not.
const kLegalUrl = 'https://the-bully-league.vercel.app/legal';
const kTermsUrl = '$kLegalUrl#terms';
const kPrivacyUrl = '$kLegalUrl#privacy';

/// Opens [url] in the browser. Best-effort: returns false if it could not.
Future<bool> openExternalUrl(String url) async {
  try {
    return await launchUrl(
      Uri.parse(url),
      mode: LaunchMode.externalApplication,
    );
  } catch (_) {
    return false;
  }
}
