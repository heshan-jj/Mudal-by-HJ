import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../src/rust/api.dart';
import '../../state/app_state.dart';
import '../../theme/app_controls.dart';
import '../../theme/app_theme.dart';

const List<String> _directions = ['expense', 'income', 'transfer'];
const List<String> _editableRoles = [
  'amount',
  'merchant',
  'account',
  'balance',
  'date',
];

String directionLabel(String direction) => switch (direction) {
  'income' => 'Income',
  'transfer' => 'Transfer',
  _ => 'Expense',
};

String _roleLabel(String role) => switch (role) {
  'amount' => 'Amount',
  'merchant' => 'Merchant',
  'account' => 'Account',
  'balance' => 'Balance after',
  'date' => 'Date',
  _ => role,
};

Color _roleColor(String role, ColorScheme scheme) => switch (role) {
  'amount' => const Color(0xFFD9822B),
  'merchant' => const Color(0xFF28966E),
  'account' => scheme.primary,
  'balance' => const Color(0xFF7D66F0),
  'date' => scheme.tertiary,
  _ => scheme.outline,
};

/// Slices a UTF-8 byte range safely (Rust offsets are UTF-8 bytes, not UTF-16).
String _sliceUtf8(List<int> bodyBytes, int start, int end) {
  final safeStart = start.clamp(0, bodyBytes.length);
  final safeEnd = end.clamp(safeStart, bodyBytes.length);
  return utf8.decode(
    bodyBytes.sublist(safeStart, safeEnd),
    allowMalformed: true,
  );
}

/// Prompts the user for a sender and sample SMS body, then opens `SmsBuilderScreen`.
Future<TemplateSaveResultDto?> promptPasteSampleSms(
  BuildContext context, {
  required AppState appState,
}) async {
  final sample = await showDialog<(String, String)>(
    context: context,
    builder: (_) => const _PasteSampleSmsDialog(),
  );
  if (sample == null || !context.mounted) return null;

  return SmsBuilderScreen.open(
    context,
    appState: appState,
    sender: sample.$1,
    body: sample.$2,
  );
}

class _PasteSampleSmsDialog extends StatefulWidget {
  const _PasteSampleSmsDialog();

  @override
  State<_PasteSampleSmsDialog> createState() => _PasteSampleSmsDialogState();
}

class _PasteSampleSmsDialogState extends State<_PasteSampleSmsDialog> {
  final _senderController = TextEditingController();
  final _bodyController = TextEditingController();
  String? _errorText;

  @override
  void dispose() {
    _senderController.dispose();
    _bodyController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Paste sample SMS'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const AppFieldLabel('Sender name'),
            TextField(
              key: const Key('paste_sms_sender'),
              controller: _senderController,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(hintText: 'e.g. COMBANK'),
            ),
            const SizedBox(height: 14),
            const AppFieldLabel('SMS message'),
            TextField(
              key: const Key('paste_sms_body'),
              controller: _bodyController,
              maxLines: 4,
              textAlignVertical: TextAlignVertical.top,
              decoration: const InputDecoration(
                hintText: 'Paste the full bank alert text',
                alignLabelWithHint: true,
              ),
            ),
            if (_errorText != null) ...[
              const SizedBox(height: 8),
              Text(
                _errorText!,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('paste_sms_continue'),
          onPressed: () {
            final sender = _senderController.text.trim();
            final body = _bodyController.text.trim();
            if (sender.isEmpty || body.isEmpty) {
              setState(() {
                _errorText = 'Enter both a sender name and SMS text.';
              });
              return;
            }
            Navigator.of(context).pop((sender, body));
          },
          child: const Text('Analyze'),
        ),
      ],
    );
  }
}

/// Auto-Guess & Confirm (+ Tap to Fix) SMS format builder.
class SmsBuilderScreen extends StatefulWidget {
  const SmsBuilderScreen({
    super.key,
    required this.appState,
    required this.sender,
    required this.body,
  });

  final AppState appState;
  final String sender;
  final String body;

  static Future<TemplateSaveResultDto?> open(
    BuildContext context, {
    required AppState appState,
    required String sender,
    required String body,
  }) {
    return Navigator.of(context).push<TemplateSaveResultDto>(
      MaterialPageRoute(
        builder: (_) =>
            SmsBuilderScreen(appState: appState, sender: sender, body: body),
      ),
    );
  }

  @override
  State<SmsBuilderScreen> createState() => _SmsBuilderScreenState();
}

class _SmsBuilderScreenState extends State<SmsBuilderScreen> {
  late final List<int> _bodyBytes = utf8.encode(widget.body);
  late final TextEditingController _nameController;
  late final TextEditingController _senderPatternController;
  late final TextEditingController _regexController;

  List<TokenSpanDto> _tokens = const [];
  List<SpanAssignmentDto> _assignments = [];
  String _direction = 'expense';
  int _matchCount = 0;
  String? _activeRole;
  bool _hasPickedInSession = false;

  bool _loading = true;
  bool _saving = false;
  bool _previewing = false;
  String? _loadError;
  String? _error;
  int _previewSeq = 0;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(
      text: '${widget.sender} ${directionLabel(_direction)}',
    );
    _senderPatternController = TextEditingController(text: widget.sender);
    _regexController = TextEditingController();
    _loadAutoGuess();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _senderPatternController.dispose();
    _regexController.dispose();
    super.dispose();
  }

  Future<void> _loadAutoGuess() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final guess = await widget.appState.repository.autoGuessSms(
        widget.sender,
        widget.body,
      );
      if (!mounted) return;
      setState(() {
        _tokens = guess.tokens;
        _direction = guess.direction;
        _assignments = List<SpanAssignmentDto>.from(guess.assignments);
        _matchCount = guess.matchCount;
        _nameController.text =
            '${widget.sender} ${directionLabel(guess.direction)}';
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = e.toString();
        _loading = false;
      });
    }
  }

  SpanAssignmentDto? _assignmentFor(String role) {
    for (final span in _assignments) {
      if (span.role == role) return span;
    }
    return null;
  }

  String _roleText(String role) {
    final span = _assignmentFor(role);
    if (span == null) return role == 'amount' ? 'Missing' : 'None';
    return _sliceUtf8(_bodyBytes, span.start, span.end);
  }

  String? _tokenRole(TokenSpanDto token) {
    for (final span in _assignments) {
      if (token.start < span.end && span.start < token.end) {
        return span.role;
      }
    }
    return null;
  }

  void _toggleRolePicker(String role) {
    setState(() {
      if (_activeRole == role) {
        _activeRole = null;
        _hasPickedInSession = false;
      } else {
        _activeRole = role;
        _hasPickedInSession = false;
      }
      _error = null;
    });
  }

  void _onTokenTap(TokenSpanDto token) {
    final role = _activeRole;
    if (role == null) return;

    int newStart = token.start;
    int newEnd = token.end;
    final existing = _assignmentFor(role);

    if (_hasPickedInSession && existing != null) {
      final tokenIndices = _tokens
          .where((t) => t.start < existing.end && existing.start < t.end)
          .map((t) => t.index)
          .toList();
      if (tokenIndices.isNotEmpty) {
        final minIdx = tokenIndices.first;
        final maxIdx = tokenIndices.last;
        if (token.index == minIdx - 1 || token.index == maxIdx + 1) {
          newStart = existing.start < token.start
              ? existing.start
              : token.start;
          newEnd = existing.end > token.end ? existing.end : token.end;
        }
      }
    }

    setState(() {
      _assignments.removeWhere(
        (span) =>
            span.role == role || (newStart < span.end && span.start < newEnd),
      );
      _assignments.add(
        SpanAssignmentDto(start: newStart, end: newEnd, role: role),
      );
      _assignments.sort((a, b) => a.start.compareTo(b.start));
      _hasPickedInSession = true;
      _error = null;
    });
    _refreshPreview();
  }

  void _clearActiveRole() {
    final role = _activeRole;
    if (role == null) return;
    setState(() {
      _assignments.removeWhere((span) => span.role == role);
      _hasPickedInSession = false;
      _error = null;
    });
    _refreshPreview();
  }

  void _cycleDirection() {
    final nextIdx = (_directions.indexOf(_direction) + 1) % _directions.length;
    setState(() {
      _direction = _directions[nextIdx];
      _error = null;
    });
    _refreshPreview();
  }

  String? get _regexOverride {
    final trimmed = _regexController.text.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  Future<void> _refreshPreview() async {
    final seq = ++_previewSeq;
    final regex = _regexOverride;
    if (regex == null && _assignmentFor('amount') == null) {
      setState(() {
        _matchCount = 0;
        _previewing = false;
      });
      return;
    }

    setState(() {
      _previewing = true;
      _error = null;
    });
    try {
      final count = await widget.appState.repository.previewTemplateMatches(
        sender: _senderPatternController.text.trim().isEmpty
            ? widget.sender
            : _senderPatternController.text.trim(),
        body: widget.body,
        direction: _direction,
        assignments: List<SpanAssignmentDto>.unmodifiable(_assignments),
        regexOverride: regex,
      );
      if (!mounted || seq != _previewSeq) return;
      setState(() {
        _matchCount = count;
        _previewing = false;
      });
    } catch (e) {
      if (!mounted || seq != _previewSeq) return;
      setState(() {
        _previewing = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _saveAndScan() async {
    final name = _nameController.text.trim().isEmpty
        ? '${widget.sender} ${directionLabel(_direction)}'
        : _nameController.text.trim();
    final senderPattern = _senderPatternController.text.trim().isEmpty
        ? widget.sender
        : _senderPatternController.text.trim();
    final regex = _regexOverride;

    if (regex == null && _assignmentFor('amount') == null) {
      setState(() => _error = 'Tap Amount and pick the amount text first.');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    final TemplateSaveResultDto result;
    try {
      result = await widget.appState.repository.saveTemplateAndBackfill(
        name: name,
        senderPattern: senderPattern,
        sampleBody: widget.body,
        direction: _direction,
        assignments: List<SpanAssignmentDto>.unmodifiable(_assignments),
        regexOverride: regex,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.toString();
      });
      return;
    }

    // Keep post-save refresh isolated so a refresh failure cannot invite a duplicate save.
    var refreshFailed = false;
    try {
      await widget.appState.refreshAll();
      refreshFailed = widget.appState.lastError != null;
    } catch (_) {
      refreshFailed = true;
    }

    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final refreshSuffix = refreshFailed ? ' · refresh will retry' : '';
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          'Saved format · ${result.backfilledCount} imported$refreshSuffix',
        ),
      ),
    );
    await Navigator.of(context).maybePop(result);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final semantic = AppSemanticColors.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final matchGreen = semantic.positive;
    final matchLabel = '$_matchCount ${_matchCount == 1 ? 'match' : 'matches'}';

    return Scaffold(
      appBar: AppBar(
        title: Text('Teach ${widget.sender}'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Center(
              child: Container(
                key: const Key('sms_match_pill'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: matchGreen.withValues(alpha: isDark ? 0.22 : 0.14),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  _previewing ? '...' : matchLabel,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: matchGreen,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _loadError != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _loadError!,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.error,
                      ),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton(
                      onPressed: _loadAutoGuess,
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            )
          : Column(
              children: [
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(18, 10, 18, 24),
                    children: [
                      Container(
                        key: const Key('sms_token_box'),
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: scheme.surface,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: _activeRole != null
                                ? _roleColor(_activeRole!, scheme)
                                : theme.dividerColor,
                            width: _activeRole != null ? 1.8 : 1,
                          ),
                        ),
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 8,
                          children: [
                            for (final token in _tokens)
                              _TokenChip(
                                key: Key('sms_token_${token.index}'),
                                text: token.text,
                                roleColor: _tokenRole(token) == null
                                    ? null
                                    : _roleColor(_tokenRole(token)!, scheme),
                                isPicking: _activeRole != null,
                                isDark: isDark,
                                onTap: _activeRole == null
                                    ? null
                                    : () => _onTokenTap(token),
                              ),
                          ],
                        ),
                      ),
                      if (_activeRole != null) ...[
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Tap a token for ${_roleLabel(_activeRole!)}'
                                ' · tap next word to extend',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: _roleColor(_activeRole!, scheme),
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (_assignmentFor(_activeRole!) != null)
                              TextButton(
                                onPressed: _clearActiveRole,
                                child: const Text('Clear'),
                              ),
                            TextButton(
                              onPressed: () => setState(() {
                                _activeRole = null;
                                _hasPickedInSession = false;
                              }),
                              child: const Text('Done'),
                            ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 20),
                      Padding(
                        padding: const EdgeInsets.only(left: 4, bottom: 8),
                        child: Text(
                          'Auto-detected fields · tap any row to fix',
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                      Card(
                        child: Column(
                          children: [
                            InkWell(
                              key: const Key('field_row_direction'),
                              onTap: _cycleDirection,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 15,
                                ),
                                child: Row(
                                  children: [
                                    Text(
                                      'Type',
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                            color: scheme.onSurfaceVariant,
                                          ),
                                    ),
                                    const Spacer(),
                                    Text(
                                      directionLabel(_direction),
                                      style: theme.textTheme.titleMedium
                                          ?.copyWith(color: scheme.primary),
                                    ),
                                    const SizedBox(width: 6),
                                    Icon(
                                      Icons.swap_horiz_rounded,
                                      size: 20,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            for (final role in _editableRoles) ...[
                              const Divider(),
                              InkWell(
                                key: Key('field_row_$role'),
                                onTap: () => _toggleRolePicker(role),
                                child: Container(
                                  color: _activeRole == role
                                      ? _roleColor(
                                          role,
                                          scheme,
                                        ).withValues(alpha: isDark ? 0.16 : 0.1)
                                      : null,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 15,
                                  ),
                                  child: Row(
                                    children: [
                                      Container(
                                        width: 10,
                                        height: 10,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: _roleColor(role, scheme),
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Text(
                                        _roleLabel(role),
                                        style: theme.textTheme.bodyMedium
                                            ?.copyWith(
                                              color: scheme.onSurfaceVariant,
                                            ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Text(
                                          _roleText(role),
                                          textAlign: TextAlign.right,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.titleMedium
                                              ?.copyWith(
                                                color:
                                                    _assignmentFor(role) == null
                                                    ? (role == 'amount'
                                                          ? scheme.error
                                                          : scheme
                                                                .onSurfaceVariant)
                                                    : scheme.onSurface,
                                              ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      Card(
                        child: Theme(
                          data: theme.copyWith(
                            dividerColor: Colors.transparent,
                          ),
                          child: ExpansionTile(
                            tilePadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 4,
                            ),
                            childrenPadding: const EdgeInsets.fromLTRB(
                              16,
                              0,
                              16,
                              16,
                            ),
                            title: Text(
                              'Advanced pattern & regex',
                              style: theme.textTheme.titleMedium,
                            ),
                            children: [
                              const SizedBox(height: 8),
                              const AppFieldLabel('Format name'),
                              TextField(
                                controller: _nameController,
                                decoration: const InputDecoration(
                                  hintText: 'e.g. ComBank Expense',
                                ),
                              ),
                              const SizedBox(height: 14),
                              const AppFieldLabel('Sender pattern'),
                              TextField(
                                controller: _senderPatternController,
                                onChanged: (_) => _refreshPreview(),
                                decoration: const InputDecoration(
                                  hintText: 'e.g. COMBANK',
                                ),
                              ),
                              const SizedBox(height: 14),
                              const AppFieldLabel('Custom regex (optional)'),
                              TextField(
                                controller: _regexController,
                                onChanged: (_) => _refreshPreview(),
                                decoration: const InputDecoration(
                                  hintText: 'Named groups: amount, merchant...',
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (_error != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          _error!,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: scheme.error,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: scheme.surface,
                    border: Border(
                      top: BorderSide(color: theme.dividerColor, width: 1),
                    ),
                  ),
                  child: SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
                      child: SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          key: const Key('save_template_button'),
                          onPressed: _saving ? null : _saveAndScan,
                          child: Text(
                            _saving ? 'Saving...' : 'Looks right — Save & scan',
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

class _TokenChip extends StatelessWidget {
  const _TokenChip({
    super.key,
    required this.text,
    required this.roleColor,
    required this.isPicking,
    required this.isDark,
    this.onTap,
  });

  final String text;
  final Color? roleColor;
  final bool isPicking;
  final bool isDark;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = roleColor;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: color != null
              ? color.withValues(alpha: isDark ? 0.26 : 0.16)
              : (isPicking ? scheme.surfaceContainerHigh : Colors.transparent),
          borderRadius: BorderRadius.circular(8),
          border: color != null
              ? Border.all(color: color.withValues(alpha: 0.65), width: 1)
              : (isPicking
                    ? Border.all(color: theme.dividerColor, width: 1)
                    : null),
        ),
        child: Text(
          text,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: color ?? scheme.onSurface,
            fontWeight: color != null ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ),
    );
  }
}
