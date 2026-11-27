import 'dart:async';

import 'package:flutter/material.dart';
import 'package:yonc_flutter/yonc_flutter.dart';

// Device attestation for this example, from the command line:
//   flutter run --dart-define=YONC_APPLICATION_ID=<issued by YOnC> --dart-define=YONC_REPORTING_ID=<label>
// Both empty: Turbo connects without attestation, which the network admits only while attestation
// is not enforced. A real app passes its signed-in user's opaque label.
const String applicationId = String.fromEnvironment('YONC_APPLICATION_ID');
const String reportingId = String.fromEnvironment('YONC_REPORTING_ID');

bool get attested => applicationId.isNotEmpty && reportingId.isNotEmpty;

void main() => runApp(const ExampleApp());

class ExampleApp extends StatelessWidget {
  const ExampleApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'YOnC example',
    theme: ThemeData(colorSchemeSeed: Colors.teal),
    home: const HomePage(),
  );
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  Yonc? _yonc;

  /// Why the SDK is not available: iOS below 26, or a configuration the SDK rejected.
  String? _unavailable;

  StreamSubscription<void>? _showTurbo;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _showTurbo?.cancel();
    super.dispose();
  }

  Future<void> _start() async {
    try {
      // Once per process; every later call with the same arguments returns the same handle.
      final Yonc yonc = await Yonc.create(
        name: 'yonc-flutter-example',
        version: '0.6.0',
        attestation: attested
            ? const AttestationConfig(
                applicationId: applicationId,
                externalReportingId: reportingId,
              )
            : null,
        androidNotification: const EngineNotification(
          title: 'YOnC example',
          icon: 'ic_stat_example',
        ),
      );
      // The user tapped Turbo's notification: this screen already shows Turbo.
      _showTurbo = yonc.turbo.showRequested.listen(
        (_) => _say('Opened from the Turbo notification'),
      );
      setState(() => _yonc = yonc);
      // Local files + the catalogue the network offers this device.
      await yonc.models.initialize();
    } on YoncException catch (e) {
      setState(
        () => _unavailable = e.code == YoncErrorCode.unsupportedPlatform
            ? 'YOnC needs iOS 26 or later.'
            : '${e.code.name}: ${e.message}',
      );
    }
  }

  void _say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final Yonc? yonc = _yonc;
    return Scaffold(
      appBar: AppBar(title: const Text('YOnC example')),
      body: yonc == null
          ? Center(
              child: _unavailable == null
                  ? const CircularProgressIndicator()
                  : Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(_unavailable!, textAlign: TextAlign.center),
                    ),
            )
          : ListView(
              padding: const EdgeInsets.all(12),
              children: <Widget>[
                ModelCard(models: yonc.models, onError: _say),
                ChatCard(yonc: yonc, onError: _say),
                TurboCard(turbo: yonc.turbo, onError: _say),
                if (yonc.backgroundWork case final BackgroundWork work)
                  PromptsCard(work: work, onError: _say),
                if (attested) AccountCard(turbo: yonc.turbo),
              ],
            ),
    );
  }
}

/// The model the network assigns to this phone: download, progress in bytes, delete.
class ModelCard extends StatelessWidget {
  const ModelCard({super.key, required this.models, required this.onError});

  final Models models;
  final void Function(String) onError;

  Future<void> _run(Future<void> Function() call) async {
    try {
      await call();
    } on YoncException catch (e) {
      onError('${e.code.name}: ${e.message}');
    }
  }

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: StreamBuilder<ModelId?>(
        stream: models.defaultModelId,
        builder: (context, defaultId) => StreamBuilder<List<ModelEntry>>(
          stream: models.models,
          builder: (context, entries) {
            final List<ModelEntry> all = entries.data ?? <ModelEntry>[];
            final ModelEntry? entry = all
                .where((e) => e.info.id == defaultId.data)
                .firstOrNull;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('Model', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                if (entry == null)
                  const Text('Waiting for the catalogue…')
                else ...<Widget>[
                  Text(entry.info.name),
                  Text(
                    describe(entry.info),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  switch (entry) {
                    ModelNotDownloaded() => FilledButton(
                      // No id: the model the network designates for this device.
                      onPressed: () => _run(models.download),
                      child: const Text('Download'),
                    ),
                    ModelDownloading(
                      :final receivedBytes,
                      :final totalBytes,
                      :final progress,
                    ) =>
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          LinearProgressIndicator(
                            value: totalBytes > 0 ? progress : null,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            totalBytes > 0
                                ? '${formatBytes(receivedBytes)} / ${formatBytes(totalBytes)}'
                                : formatBytes(receivedBytes),
                          ),
                          TextButton(
                            onPressed: () => _run(
                              () => models.cancelDownload(entry.info.id),
                            ),
                            child: const Text('Cancel'),
                          ),
                        ],
                      ),
                    ModelLocal() => Row(
                      children: <Widget>[
                        const Expanded(child: Text('On this phone')),
                        TextButton(
                          onPressed: () =>
                              _run(() => models.delete(entry.info.id)),
                          child: const Text('Delete'),
                        ),
                      ],
                    ),
                  },
                ],
                if (all.length > 1)
                  Text(
                    '${all.length - 1} other models in the catalogue',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
              ],
            );
          },
        ),
      ),
    ),
  );
}

/// On-device chat with the downloaded model. The SDK keeps the history and builds every prompt;
/// the card hands it the next message and renders what comes back. Nothing leaves the phone.
class ChatCard extends StatefulWidget {
  const ChatCard({super.key, required this.yonc, required this.onError});

  final Yonc yonc;
  final void Function(String) onError;

  @override
  State<ChatCard> createState() => _ChatCardState();
}

class _ChatCardState extends State<ChatCard> {
  final TextEditingController _draft = TextEditingController();

  /// The open conversation. The SDK keeps its history and builds every prompt from it.
  LocalChatSession? _session;
  StreamSubscription<TokenEvent>? _reply;

  /// The committed exchanges, answer text only, as the SDK keeps them.
  List<ChatMessage> _history = <ChatMessage>[];

  /// The message in flight and its answer so far; null between replies.
  String? _question;
  String _answer = '';
  String? _error;

  /// True while a turn waits for its model: Turbo is leaving the engine, or the model is loading.
  bool _loadingModel = false;
  StreamSubscription<bool>? _loading;

  @override
  void dispose() {
    _reply?.cancel();
    _loading?.cancel();
    _session?.close();
    _draft.dispose();
    super.dispose();
  }

  /// The open conversation, or a new one: on the chat's model (`LocalChat.model`) when it is on
  /// the phone, otherwise on the first downloaded model. Null when no model is downloaded.
  Future<LocalChatSession?> _openSession() async {
    final LocalChatSession? open = _session;
    if (open != null) return open;
    final ModelEntry? chatModel = widget.yonc.localChat.currentModel;
    final ModelLocal? local = chatModel is ModelLocal
        ? chatModel
        : widget.yonc.models.current?.whereType<ModelLocal>().firstOrNull;
    if (local == null) return null;
    final LocalChatSession session = await widget.yonc.localChat.session(local);
    _session = session;
    // The first message loads the model, and with Turbo on it waits for Turbo to leave: that
    // takes seconds, so the card says so instead of showing an empty reply.
    _loading = session.loadingModel.listen((bool loading) {
      if (mounted) setState(() => _loadingModel = loading);
    });
    return session;
  }

  /// Sends the draft in the open conversation, opening one when none is open. Events flagged as
  /// thinking (models that reason) are dropped here; a real app may show them folded away. One
  /// turn at a time per session.
  Future<void> _send() async {
    final String message = _draft.text.trim();
    if (message.isEmpty || _reply != null) return;
    final LocalChatSession? opened;
    try {
      opened = await _openSession();
    } on YoncException catch (e) {
      widget.onError('${e.code.name}: ${e.message}');
      return;
    }
    if (opened == null) return;
    final LocalChatSession session = opened;
    setState(() {
      _question = message;
      _answer = '';
      _error = null;
      _draft.clear();
    });
    // Cold: listening starts the turn, cancelling the subscription stops it.
    _reply = session
        .send(message)
        .listen(
          (TokenEvent event) {
            if (!event.thinking) setState(() => _answer += event.text);
          },
          onError: (Object e) {
            setState(
              () => _error = e is YoncException
                  ? '${e.code.name}: ${e.message}'
                  : '$e',
            );
            _turnEnded(session);
          },
          onDone: () => _turnEnded(session),
          cancelOnError: true,
        );
  }

  /// The session's history is the truth: a completed, stopped or failed reply all leave their
  /// text there (a stopped one keeps what the user saw).
  Future<void> _turnEnded(LocalChatSession session) async {
    _reply = null;
    final List<ChatMessage> history = await session.history();
    if (!mounted) return;
    setState(() {
      _history = history;
      _question = null;
      _answer = '';
    });
  }

  /// Stops the reply in flight; what the user saw stays in the history.
  Future<void> _stop() async {
    final StreamSubscription<TokenEvent>? reply = _reply;
    final LocalChatSession? session = _session;
    if (reply == null || session == null) return;
    await reply.cancel();
    await _turnEnded(session);
  }

  /// Ends the conversation: a reply in flight stops, the history is discarded and the engine is
  /// given back. With Turbo off the model is unloaded; with Turbo on it stays for a short while
  /// and then Turbo returns. The next message opens a new conversation. A real app calls
  /// `close()` when its chat screen closes.
  Future<void> _close() async {
    await _reply?.cancel();
    _reply = null;
    await _loading?.cancel();
    _loading = null;
    await _session?.close();
    _session = null;
    if (!mounted) return;
    setState(() {
      _history = <ChatMessage>[];
      _question = null;
      _answer = '';
      _error = null;
      _loadingModel = false;
    });
  }

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: StreamBuilder<ChatAvailability>(
        stream: widget.yonc.localChat.availability,
        builder: (context, availability) {
          final bool ready = availability.data == ChatAvailability.ready;
          final bool replying = _question != null;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'On-device chat',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              Text(
                availabilityLabel(availability.data),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              // The model the network means chat to run on. While it is not on the phone,
              // download it in the Model card; until then a conversation opens on another
              // downloaded model.
              StreamBuilder<ModelEntry?>(
                stream: widget.yonc.localChat.model,
                builder: (context, model) => Text(
                  chatModelLabel(model.data),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              const SizedBox(height: 8),
              for (final ChatMessage m in _history)
                _ChatLine(
                  who: m.role == ChatRole.model ? 'Model' : 'You',
                  text: m.content,
                ),
              if (_question case final String question) ...<Widget>[
                _ChatLine(who: 'You', text: question),
                _ChatLine(
                  who: 'Model',
                  text: _answer.isNotEmpty
                      ? _answer
                      : (_loadingModel ? 'Loading the model…' : '…'),
                ),
              ],
              if (_error case final String error)
                Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              TextField(
                controller: _draft,
                enabled: ready && !replying,
                decoration: const InputDecoration(labelText: 'Message'),
              ),
              Row(
                children: <Widget>[
                  if (replying)
                    TextButton(onPressed: _stop, child: const Text('Stop'))
                  else
                    TextButton(
                      onPressed: ready ? _send : null,
                      child: const Text('Send'),
                    ),
                  const Spacer(),
                  if (_history.isNotEmpty || replying)
                    TextButton(
                      onPressed: _close,
                      child: const Text('Close chat'),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    ),
  );
}

class _ChatLine extends StatelessWidget {
  const _ChatLine({required this.who, required this.text});

  final String who;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          who,
          style: Theme.of(context).textTheme.labelSmall
              ?.copyWith(color: Theme.of(context).colorScheme.primary),
        ),
        Text(text),
      ],
    ),
  );
}

/// Turbo Mode: the switch, what it is doing, and what it waits for.
class TurboCard extends StatelessWidget {
  const TurboCard({super.key, required this.turbo, required this.onError});

  final Turbo turbo;
  final void Function(String) onError;

  Future<void> _run(Future<void> Function() call) async {
    try {
      await call();
    } on YoncException catch (e) {
      onError('${e.code.name}: ${e.message}');
    }
  }

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: StreamBuilder<TurboStatus>(
        stream: turbo.status,
        builder: (context, status) {
          final TurboStatus s = status.data ?? TurboStatus.off;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Turbo Mode'),
                subtitle: Text(statusLabel(s)),
                value: s != TurboStatus.off,
                // Nothing to pass: the network picks which downloaded model runs. Switched on
                // before a download finished, Turbo waits for the first model.
                onChanged: (on) => _run(on ? turbo.start : turbo.stop),
              ),
              if (s == TurboStatus.waitingForSafeState)
                StreamBuilder<SafeState>(
                  stream: turbo.safeState,
                  builder: (context, safe) => Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Text('Waiting for:'),
                      for (final SafeCondition c
                          in safe.data?.unmet ?? <SafeCondition>[])
                        Text('• ${conditionLabel(c)}'),
                    ],
                  ),
                ),
              StreamBuilder<TurboStats>(
                stream: turbo.stats,
                builder: (context, stats) => Text(
                  '${stats.data?.tasksDone ?? 0} tasks · '
                  '${stats.data?.tokensGenerated ?? 0} tokens',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              StreamBuilder<AttestationState>(
                stream: turbo.attestation,
                builder: (context, attestation) => switch (attestation.data) {
                  AttestationFailed(:final failure, :final retryable) => Row(
                    children: <Widget>[
                      Expanded(child: Text('Not admitted: $failure')),
                      if (retryable)
                        TextButton(
                          onPressed: () => _run(turbo.retryAttestation),
                          child: const Text('Try again'),
                        ),
                    ],
                  ),
                  _ => const SizedBox.shrink(),
                },
              ),
            ],
          );
        },
      ),
    ),
  );
}

/// Android only: what only the user can grant. The SDK reports it; the app asks.
class PromptsCard extends StatelessWidget {
  const PromptsCard({super.key, required this.work, required this.onError});

  final BackgroundWork work;
  final void Function(String) onError;

  Future<void> _run(Future<bool> Function() call) async {
    try {
      await call();
    } on YoncException catch (e) {
      onError('${e.code.name}: ${e.message}');
    }
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<bool>(
    stream: work.restricted,
    builder: (context, restricted) => StreamBuilder<bool>(
      stream: work.notificationsEnabled,
      builder: (context, notifications) {
        final bool askBackground = restricted.data ?? false;
        final bool askNotifications = notifications.data == false;
        if (!askBackground && !askNotifications) return const SizedBox.shrink();
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                if (askBackground)
                  _Prompt(
                    text:
                        'This phone stops apps in the background. Allow background running '
                        'for Turbo to work.',
                    action: 'Allow',
                    onPressed: () => _run(work.openSettings),
                  ),
                if (askNotifications)
                  _Prompt(
                    text: "Notifications are off, so Turbo can't show what it is doing.",
                    action: 'Allow',
                    onPressed: () => _run(
                      () => work.requestNotifications(fallbackToSettings: true),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

class _Prompt extends StatelessWidget {
  const _Prompt({
    required this.text,
    required this.action,
    required this.onPressed,
  });

  final String text;
  final String action;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Row(
    children: <Widget>[
      Expanded(child: Text(text)),
      TextButton(onPressed: onPressed, child: Text(action)),
    ],
  );
}

/// The account the network credits. A real app switches it when its user signs in to another
/// account, and passes the current label to `Yonc.create` on every launch.
class AccountCard extends StatefulWidget {
  const AccountCard({super.key, required this.turbo});

  final Turbo turbo;

  @override
  State<AccountCard> createState() => _AccountCardState();
}

class _AccountCardState extends State<AccountCard> {
  final TextEditingController _label = TextEditingController(text: reportingId);
  String? _error;

  Future<void> _switch() async {
    try {
      await widget.turbo.setReportingLabel(_label.text);
      setState(() => _error = null);
    } on YoncException catch (e) {
      setState(() => _error = e.message);
    }
  }

  @override
  void dispose() {
    _label.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: <Widget>[
          Expanded(
            child: TextField(
              controller: _label,
              decoration: InputDecoration(
                labelText: 'Account label',
                errorText: _error,
              ),
            ),
          ),
          TextButton(onPressed: _switch, child: const Text('Switch')),
        ],
      ),
    ),
  );
}

/// Whether a message can run now. Chat and Turbo share the device's one engine.
String availabilityLabel(ChatAvailability? a) => switch (a) {
  ChatAvailability.ready =>
    'Runs on this phone with the downloaded model; nothing leaves the device. '
        'A message pauses Turbo, and Turbo comes back after the chat is closed.',
  ChatAvailability.noModel => 'No model on the device yet.',
  // Never reported as the availability: it is the reason a single message failed.
  ChatAvailability.turboOn => 'Turbo took the engine: send again.',
  null => 'Waiting for the SDK…',
};

/// The chat's model (`LocalChat.model`) and where it is.
String chatModelLabel(ModelEntry? m) => switch (m) {
  null => 'Chat model: not named yet.',
  ModelLocal(:final info) => 'Chat model: ${info.name} (on this phone).',
  ModelDownloading(:final info) => 'Chat model: ${info.name} (downloading).',
  ModelNotDownloaded(:final info) =>
    'Chat model: ${info.name} (not downloaded).',
};

/// What the user does about each condition.
String conditionLabel(SafeCondition c) => switch (c) {
  SafeCondition.charging => 'Plug in the charger',
  SafeCondition.wifi => 'Connect to Wi-Fi',
  SafeCondition.screenLocked => 'Lock the screen',
  SafeCondition.thermal => 'Let the phone cool down',
  SafeCondition.backgroundWork => 'Allow background running',
  SafeCondition.onDeviceChat => 'Paused while you chat',
};

String statusLabel(TurboStatus s) => switch (s) {
  TurboStatus.off => 'Off',
  TurboStatus.waitingForSafeState => 'Waiting',
  TurboStatus.connecting => 'Connecting',
  TurboStatus.preparing => 'Loading the model',
  TurboStatus.connected => 'Ready for tasks',
  TurboStatus.working => 'Working on a task',
  TurboStatus.error => 'Reconnecting',
  TurboStatus.attestationFailed => 'Not admitted',
};

/// `tier · quant · size`; the SDK hands out bytes, the units are the app's.
String describe(ModelInfo info) => <String>[
  info.tier,
  info.quant,
  if (info.sizeBytes > 0) formatBytes(info.sizeBytes),
].where((s) => s.isNotEmpty).join(' · ');

String formatBytes(int bytes) => bytes >= 1000000000
    ? '${(bytes / 1e9).toStringAsFixed(1)} GB'
    : '${(bytes / 1e6).round()} MB';
