import 'package:flutter/material.dart';
import '../models/bangumi_models.dart';

/// Central decoupled navigation hooks registered by the app shell so every
/// feature module can navigate seamlessly to any detail/modal screen without
/// circular imports.
class KomaNav {
  static Future<void> Function(BuildContext context, BgmSubject subject)?
      openSubject;
  static Future<void> Function(BuildContext context, int subjectId)?
      openSubjectById;
  static Future<void> Function(
    BuildContext context,
    String username, {
    BgmUser? initialUser,
    bool promptAddFriend,
  })? openUser;
  static Future<void> Function(BuildContext context, BgmSubject subject,
      {int? userScore, String? userComment})? openShareStudio;
  static Future<void> Function(BuildContext context, BgmUser user)? openUserQr;
  static Future<void> Function(BuildContext context)? openQrScanner;
  static Future<void> Function(BuildContext context, {String? initialQuery})?
      openSearch;
  static Future<void> Function(BuildContext context, BgmUser peer,
      {BgmSubject? attachSubject})? openChatWithUser;
  static Future<void> Function(BuildContext context)? openAuth;
  static Future<bool> Function(BuildContext context,
      {String initialUrl, String? title})? openWebVerify;
  static Future<void> Function(BuildContext context)? openSettings;
  static Future<void> Function(BuildContext context, int topicId, String kind,
      {String? title})? openTopic;
  static Future<void> Function(BuildContext context, String groupName,
      {BgmGroup? initialGroup})? openGroup;
  static Future<void> Function(BuildContext context, int characterId,
      {BgmCharacter? initial})? openCharacter;
  static Future<void> Function(BuildContext context, int personId,
      {BgmPerson? initial})? openPerson;
  static Future<void> Function(BuildContext context)? openNotify;
  static Future<void> Function(BuildContext context)? openSchedule;
  static Future<void> Function(BuildContext context)? openRss;
  static Future<void> Function(BuildContext context)? openAnimeScene;
  static Future<void> Function(BuildContext context)? openBackup;
  static Future<void> Function(BuildContext context)? openPeoplePrefs;
  static Future<void> Function(BuildContext context)? openFeedback;
  static Future<bool> Function(BuildContext context, String rawText)?
      openDeepLink;

  static Future<void> toSubject(BuildContext context, BgmSubject subject) =>
      openSubject?.call(context, subject) ?? Future.value();

  static Future<void> toSubjectById(BuildContext context, int subjectId) =>
      openSubjectById?.call(context, subjectId) ?? Future.value();

  static Future<void> toUser(
    BuildContext context,
    String username, {
    BgmUser? initialUser,
    bool promptAddFriend = false,
  }) =>
      openUser?.call(
        context,
        username,
        initialUser: initialUser,
        promptAddFriend: promptAddFriend,
      ) ??
      Future.value();

  static Future<void> toShareStudio(
    BuildContext context,
    BgmSubject subject, {
    int? userScore,
    String? userComment,
  }) =>
      openShareStudio?.call(
        context,
        subject,
        userScore: userScore,
        userComment: userComment,
      ) ??
      Future.value();

  static Future<void> toUserQr(BuildContext context, BgmUser user) =>
      openUserQr?.call(context, user) ?? Future.value();

  static Future<void> toQrScanner(BuildContext context) =>
      openQrScanner?.call(context) ?? Future.value();

  static Future<void> toSearch(BuildContext context, {String? initialQuery}) =>
      openSearch?.call(context, initialQuery: initialQuery) ?? Future.value();

  static Future<void> toChatWithUser(
    BuildContext context,
    BgmUser peer, {
    BgmSubject? attachSubject,
  }) =>
      openChatWithUser?.call(context, peer, attachSubject: attachSubject) ??
      Future.value();

  static Future<void> toAuth(BuildContext context) =>
      openAuth?.call(context) ?? Future.value();

  static Future<bool> toWebVerify(
    BuildContext context, {
    String initialUrl = 'https://bgm.tv/pm',
    String? title,
  }) =>
      openWebVerify?.call(context, initialUrl: initialUrl, title: title) ??
      Future.value(false);

  static Future<void> toSettings(BuildContext context) =>
      openSettings?.call(context) ?? Future.value();

  static Future<void> toTopic(
    BuildContext context,
    int topicId,
    String kind, {
    String? title,
  }) =>
      openTopic?.call(context, topicId, kind, title: title) ?? Future.value();

  static Future<void> toGroup(
    BuildContext context,
    String groupName, {
    BgmGroup? initialGroup,
  }) =>
      openGroup?.call(context, groupName, initialGroup: initialGroup) ??
      Future.value();

  static Future<void> toCharacter(
    BuildContext context,
    int characterId, {
    BgmCharacter? initial,
  }) =>
      openCharacter?.call(context, characterId, initial: initial) ??
      Future.value();

  static Future<void> toPerson(
    BuildContext context,
    int personId, {
    BgmPerson? initial,
  }) =>
      openPerson?.call(context, personId, initial: initial) ?? Future.value();

  static Future<void> toNotify(BuildContext context) =>
      openNotify?.call(context) ?? Future.value();

  static Future<void> toSchedule(BuildContext context) =>
      openSchedule?.call(context) ?? Future.value();

  static Future<void> toRss(BuildContext context) =>
      openRss?.call(context) ?? Future.value();

  static Future<void> toAnimeScene(BuildContext context) =>
      openAnimeScene?.call(context) ?? Future.value();

  static Future<void> toBackup(BuildContext context) =>
      openBackup?.call(context) ?? Future.value();

  static Future<void> toPeoplePrefs(BuildContext context) =>
      openPeoplePrefs?.call(context) ?? Future.value();

  static Future<void> toFeedback(BuildContext context) =>
      openFeedback?.call(context) ?? Future.value();

  static Future<bool> handleDeepLink(BuildContext context, String rawText) =>
      openDeepLink?.call(context, rawText) ?? Future.value(false);
}
