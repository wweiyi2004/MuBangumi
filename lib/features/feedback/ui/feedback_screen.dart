import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/koma_theme.dart';
import '../../../core/widgets/koma_ui.dart';
import '../data/feedback_models.dart';
import '../data/feedback_service.dart';

class FeedbackScreen extends ConsumerStatefulWidget {
  const FeedbackScreen({super.key});

  @override
  ConsumerState<FeedbackScreen> createState() => _FeedbackScreenState();
}

class _FeedbackScreenState extends ConsumerState<FeedbackScreen> {
  final _formKey = GlobalKey<FormState>();
  final _messageCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();

  FeedbackCategory _category = FeedbackCategory.problem;
  bool _includeDeviceInfo = true;
  bool _submitting = false;
  bool _sent = false;
  String? _error;

  @override
  void dispose() {
    _messageCtrl.dispose();
    _emailCtrl.dispose();
    super.dispose();
  }

  String get _contentHint => switch (_category) {
        FeedbackCategory.problem => '在哪个页面、做了什么操作？实际出现了什么情况？',
        FeedbackCategory.suggestion => '在什么场景下需要？你希望怎样改进？',
        FeedbackCategory.other => '想说些什么？',
      };

  Future<void> _submit() async {
    if (_submitting || !(_formKey.currentState?.validate() ?? false)) return;
    FocusScope.of(context).unfocus();
    HapticFeedback.lightImpact();
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await ref.read(feedbackServiceProvider).submit(
            category: _category,
            message: _messageCtrl.text,
            email: _emailCtrl.text,
            includeDeviceInfo: _includeDeviceInfo,
          );
      if (!mounted) return;
      setState(() => _sent = true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is FeedbackException ? e.message : '提交失败，请检查网络后稍后重试';
      });
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return Scaffold(
      backgroundColor: c.bg,
      body: KomaAmbientCanvas(
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 16, 8),
                child: Row(
                  children: [
                    KomaIconPill(
                      icon: Icons.arrow_back_ios_new_rounded,
                      onTap: () => Navigator.of(context).maybePop(),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '意见反馈',
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.3,
                            ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 640),
                      child: _sent ? _buildSuccess(c) : _buildForm(c),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSuccess(KomaColors c) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48),
      child: KomaCard(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 60,
              height: 60,
              decoration: BoxDecoration(
                color: c.accentSoft,
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: Icon(
                Icons.mark_email_read_rounded,
                size: 30,
                color: c.accentDeep,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              '反馈已发送',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
            ),
            const SizedBox(height: 8),
            Text(
              '已通过邮件通道送达开发者，感谢你的反馈！',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: c.inkSecondary),
            ),
            const SizedBox(height: 24),
            KomaPressScale(
              haptic: true,
              onTap: () => Navigator.of(context).maybePop(),
              child: Container(
                height: 44,
                padding: const EdgeInsets.symmetric(horizontal: 32),
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: [c.accent, c.accentDeep]),
                  borderRadius: BorderRadius.circular(999),
                ),
                alignment: Alignment.center,
                child: const Text(
                  '完成',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildForm(KomaColors c) {
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          KomaCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '反馈类型',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: c.ink,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: FeedbackCategory.values.map((cat) {
                    final selected = _category == cat;
                    return KomaTagPill(
                      label: cat.label,
                      color: selected ? c.accentDeep : c.inkSecondary,
                      filled: selected,
                      onTap: _submitting
                          ? null
                          : () {
                              HapticFeedback.selectionClick();
                              setState(() => _category = cat);
                            },
                    );
                  }).toList(),
                ),
                const SizedBox(height: 16),
                Text(
                  '详细内容',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: c.ink,
                  ),
                ),
                const SizedBox(height: 8),
                TextFormField(
                  controller: _messageCtrl,
                  enabled: !_submitting,
                  maxLines: 6,
                  minLines: 4,
                  maxLength: 4000,
                  style: TextStyle(fontSize: 13.5, color: c.ink),
                  decoration: InputDecoration(
                    hintText: _contentHint,
                    hintStyle: TextStyle(fontSize: 12.5, color: c.inkMuted),
                    filled: true,
                    fillColor: c.surfaceSubtle,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: c.border, width: 0.7),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: c.border, width: 0.7),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: c.accent, width: 1.2),
                    ),
                  ),
                  validator: (val) {
                    final text = (val ?? '').trim();
                    if (text.isEmpty) return '请先填写反馈内容';
                    if (text.length > 4000) return '反馈内容不能超过 4000 字';
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                Text(
                  '联系邮箱（选填）',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: c.ink,
                  ),
                ),
                const SizedBox(height: 8),
                TextFormField(
                  controller: _emailCtrl,
                  enabled: !_submitting,
                  keyboardType: TextInputType.emailAddress,
                  style: TextStyle(fontSize: 13.5, color: c.ink),
                  decoration: InputDecoration(
                    hintText: '如需回复请填写邮箱',
                    hintStyle: TextStyle(fontSize: 12.5, color: c.inkMuted),
                    filled: true,
                    fillColor: c.surfaceSubtle,
                    isDense: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: c.border, width: 0.7),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: c.border, width: 0.7),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: c.accent, width: 1.2),
                    ),
                  ),
                  validator: (val) {
                    final text = (val ?? '').trim();
                    if (text.isEmpty) return null;
                    if (!FeedbackService.isValidEmail(text)) {
                      return '请输入有效的联系邮箱';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '附带版本与平台信息',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: c.ink,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '仅包含版本号、构建号与系统类型，不含账号凭据',
                            style: TextStyle(fontSize: 11, color: c.inkMuted),
                          ),
                        ],
                      ),
                    ),
                    Switch.adaptive(
                      value: _includeDeviceInfo,
                      activeTrackColor: c.accent,
                      onChanged: _submitting
                          ? null
                          : (v) => setState(() => _includeDeviceInfo = v),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: c.danger.withValues(alpha: c.isDark ? 0.16 : 0.10),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: c.danger.withValues(alpha: 0.35),
                  width: 0.8,
                ),
              ),
              child: Row(
                children: [
                  Icon(Icons.error_outline_rounded, size: 16, color: c.danger),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _error!,
                      style: TextStyle(fontSize: 12.5, color: c.danger),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),
          KomaPressScale(
            haptic: true,
            onTap: _submitting ? null : _submit,
            child: Container(
              height: 46,
              decoration: BoxDecoration(
                gradient: LinearGradient(colors: [c.accent, c.accentDeep]),
                borderRadius: BorderRadius.circular(999),
                boxShadow: [
                  BoxShadow(
                    color: c.accent.withValues(alpha: 0.25),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              alignment: Alignment.center,
              child: _submitting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.send_rounded,
                          size: 16,
                          color: Colors.white,
                        ),
                        SizedBox(width: 8),
                        Text(
                          '发送反馈',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
