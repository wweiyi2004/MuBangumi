import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'app/koma_shell.dart';
import 'core/models/bangumi_models.dart';
import 'core/navigation/koma_navigator.dart';
import 'core/theme/koma_theme.dart';
import 'core/theme/settings_provider.dart';
import 'core/widgets/koma_ui.dart';
import 'features/anime_scene/ui/anime_scene_screen.dart';
import 'features/backup/ui/backup_screen.dart';
import 'features/community/chat_room_screen.dart';
import 'features/community/group_detail_screen.dart';
import 'features/community/notify_screen.dart';
import 'features/community/topic_detail_screen.dart';
import 'features/discover/search_screen.dart';
import 'features/feedback/ui/feedback_screen.dart';
import 'features/mono/mono_detail_screen.dart';
import 'features/people/ui/people_prefs_screen.dart';
import 'features/profile/profile_screen.dart';
import 'features/qr/qr_scanner_screen.dart';
import 'features/qr/user_qr_dialog.dart';
import 'features/rss/ui/rss_center_screen.dart';
import 'features/schedule/ui/schedule_screen.dart';
import 'features/settings/auth_screen.dart';
import 'features/settings/settings_screen.dart';
import 'features/share/share_studio_sheet.dart';
import 'features/subject/subject_detail_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  _registerRoutes();
  runApp(const ProviderScope(child: KomaApp()));
}

void _registerRoutes() {
  KomaNav.openSubject = (context, subject) => Navigator.of(context).push(
        komaRoute(
          SubjectDetailScreen(
            subjectId: subject.id,
            initialSubject: subject,
          ),
        ),
      );

  KomaNav.openSubjectById = (context, subjectId) => Navigator.of(context).push(
        komaRoute(SubjectDetailScreen(subjectId: subjectId)),
      );

  KomaNav.openUser = (
    context,
    username, {
    initialUser,
    promptAddFriend = false,
  }) =>
      Navigator.of(context).push(
        komaRoute(
          ProfileScreen(
            username: username,
            initialUser: initialUser,
            isRootTab: false,
            promptAddFriend: promptAddFriend,
          ),
        ),
      );

  KomaNav.openShareStudio = (
    context,
    subject, {
    userScore,
    userComment,
  }) =>
      showShareStudioSheet(
        context,
        subject,
        userScore: userScore,
        userComment: userComment,
      );

  KomaNav.openUserQr = (context, user) => showUserQrDialog(context, user);

  KomaNav.openQrScanner = (context) => Navigator.of(context).push(
        komaRoute(const QrScannerScreen()),
      );

  KomaNav.openSearch = (context, {initialQuery}) => Navigator.of(context).push(
        komaRoute(SearchScreen(initialQuery: initialQuery)),
      );

  KomaNav.openChatWithUser = (context, peer, {attachSubject}) =>
      Navigator.of(context).push(
        komaRoute(
          ChatRoomScreen(
            peer: peer,
            initialAttachSubject: attachSubject,
          ),
        ),
      );

  KomaNav.openAuth = (context) => Navigator.of(context).push(
        komaRoute(const AuthScreen()),
      );

  KomaNav.openWebVerify = (
    context, {
    initialUrl = 'https://bgm.tv/pm',
    title,
  }) =>
      openBangumiWebVerifyPage(
        context,
        initialUrl: initialUrl,
        title: title,
      );

  KomaNav.openSettings = (context) => Navigator.of(context).push(
        komaRoute(const SettingsScreen()),
      );

  KomaNav.openTopic = (context, topicId, kind, {title}) =>
      Navigator.of(context).push(
        komaRoute(
          TopicDetailScreen(
            topicId: topicId,
            kind: kind,
            initialTitle: title,
          ),
        ),
      );

  KomaNav.openGroup = (context, groupName, {initialGroup}) =>
      Navigator.of(context).push(
        komaRoute(
          GroupDetailScreen(
            groupName: groupName,
            initialGroup: initialGroup,
          ),
        ),
      );

  KomaNav.openCharacter = (context, characterId, {initial}) =>
      Navigator.of(context).push(
        komaRoute(
          CharacterDetailScreen(characterId: characterId, initial: initial),
        ),
      );

  KomaNav.openPerson = (context, personId, {initial}) =>
      Navigator.of(context).push(
        komaRoute(PersonDetailScreen(personId: personId, initial: initial)),
      );

  KomaNav.openNotify = (context) => Navigator.of(context).push(
        komaRoute(const NotifyScreen()),
      );

  KomaNav.openSchedule = (context) => Navigator.of(context).push(
        komaRoute(const ScheduleScreen()),
      );

  KomaNav.openRss = (context) => Navigator.of(context).push(
        komaRoute(const RssCenterScreen()),
      );

  KomaNav.openAnimeScene = (context) => Navigator.of(context).push(
        komaRoute(const AnimeSceneScreen()),
      );

  KomaNav.openBackup = (context) => Navigator.of(context).push(
        komaRoute(const BackupScreen()),
      );

  KomaNav.openPeoplePrefs = (context) => Navigator.of(context).push(
        komaRoute(const PeoplePrefsScreen()),
      );

  KomaNav.openFeedback = (context) => Navigator.of(context).push(
        komaRoute(const FeedbackScreen()),
      );

  KomaNav.openDeepLink = (context, rawText) async {
    final link = KomaDeepLink.parse(rawText);
    if (link == null) return false;
    switch (link.kind) {
      case KomaDeepLinkKind.subject:
        await KomaNav.toSubjectById(context, link.id);
      case KomaDeepLinkKind.character:
        await KomaNav.toCharacter(context, link.id);
      case KomaDeepLinkKind.person:
        await KomaNav.toPerson(context, link.id);
      case KomaDeepLinkKind.user:
        await KomaNav.toUser(
          context,
          link.slug,
          promptAddFriend: link.promptAddFriend,
        );
      case KomaDeepLinkKind.groupTopic:
        await KomaNav.toTopic(context, link.id, 'group');
      case KomaDeepLinkKind.subjectTopic:
        await KomaNav.toTopic(context, link.id, 'subject');
      case KomaDeepLinkKind.group:
        await KomaNav.toGroup(context, link.slug);
      case KomaDeepLinkKind.schedule:
        await KomaNav.toSchedule(context);
      case KomaDeepLinkKind.rss:
        await KomaNav.toRss(context);
      case KomaDeepLinkKind.animeScene:
        await KomaNav.toAnimeScene(context);
    }
    return true;
  };
}

class KomaApp extends ConsumerWidget {
  const KomaApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final lightTheme = buildKomaTheme(Brightness.light, settings);
    final darkTheme = buildKomaTheme(Brightness.dark, settings);

    return MaterialApp(
      title: 'MuBangumi',
      debugShowCheckedModeBanner: false,
      theme: lightTheme,
      darkTheme: darkTheme,
      themeMode: settings.themeMode,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [
        Locale('zh', 'CN'),
        Locale('ja', 'JP'),
        Locale('en', 'US'),
      ],
      builder: (context, child) {
        final mq = MediaQuery.of(context);
        return MediaQuery(
          data: mq.copyWith(
            textScaler: TextScaler.linear(settings.fonts.scale),
          ),
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: const KomaShell(),
    );
  }
}
