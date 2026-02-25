// ignore_for_file: use_build_context_synchronously

import 'dart:async';
import 'dart:convert';

import 'package:at_auth/at_auth.dart';
import 'package:at_client_flutter/at_client_flutter.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

const String kNamespace = 'chatapp';
const String kRegistrarUrl = 'my.atsign.com';
const String kRegistrarApiKey = '5f93a2fa-2e3b-4332-9924-c29cc6e164ba';

/// AtKey naming conventions used by this app:
/// - `message.<epochMillis>` in namespace `chatapp` stores a single chat message.
/// - Shared message keys use `sharedWith=@peer` so the recipient can read them.
/// - Values are JSON strings with `id`, `text`, `from`, `to`, `createdAt`.
/// Data is always written as AtKeys (never local app files), so it syncs across
/// all devices logged into the same atSign.
class ChatKeyConventions {
  static const messagePrefix = 'message.';

  static AtKey sharedMessageKey({
    required String peerAtSign,
    required String messageId,
  }) {
    return AtKey()
      ..key = '$messagePrefix$messageId'
      ..namespace = kNamespace
      ..sharedWith = _normalizeAtSign(peerAtSign);
  }
}

String _normalizeAtSign(String value) {
  if (value.trim().isEmpty) return value.trim();
  return value.trim().startsWith('@') ? value.trim() : '@${value.trim()}';
}

void main() {
  runApp(const AtPlatformChatApp());
}

class AtPlatformChatApp extends StatelessWidget {
  const AtPlatformChatApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'atPlatform Chat',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF0E7C86)),
        useMaterial3: true,
      ),
      home: const AuthScreen(),
    );
  }
}

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final KeychainStorage _keychainStorage = KeychainStorage();
  final RegistrarService _registrar =
      RegistrarService(registrarUrl: kRegistrarUrl, apiKey: kRegistrarApiKey);

  bool _busy = false;

  Future<void> _runAuth(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Authentication error: $e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setupAtClient(
    AtAuthRequest request,
    AuthResponse response,
  ) async {
    final supportDir = await getApplicationSupportDirectory();
    final prefs = AtClientPreference()
      ..rootDomain = request.rootDomain.rootDomain
      ..rootPort = request.rootDomain.rootPort
      ..namespace = kNamespace
      ..hiveStoragePath = supportDir.path
      ..commitLogPath = supportDir.path;

    await AtClientManager.getInstance().setCurrentAtSign(
      response.atSign,
      kNamespace,
      prefs,
      enrollmentId: response.enrollmentId,
      atChops: response.atChops,
      atLookUp: response.atLookUp,
    );

    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const ChatHomeScreen()),
    );
  }

  Future<void> _loginFromKeychain() async {
    final atSigns = await _keychainStorage.getAllAtsigns();
    if (atSigns.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No keychain atSigns found.')),
      );
      return;
    }

    final request = await AtSignSelectionDialog.show(
      context,
      existingAtSigns: atSigns,
    );
    if (request == null) return;

    final authRequest = AtAuthRequest(
      request.atSign,
      rootDomain: request.rootDomain,
      atKeysIo: KeychainAtKeysIo(),
    );

    final response = await PkamDialog.show(
      context,
      request: authRequest,
      backupKeys: [KeychainAtKeysIo()],
    );

    if (response == null || !response.isSuccessful) return;
    await _setupAtClient(authRequest, response);
  }

  Future<void> _onboardNewAtSign() async {
    final request = await AtSignSelectionDialog.show(context);
    if (request == null) return;

    final onboardingRequest = request as AtOnboardingRequest;

    final cramKey = await RegistrarCramDialog.show(
      context,
      onboardingRequest,
      registrar: _registrar,
    );
    if (cramKey == null) return;

    final onboardingResponse = await CramDialog.show(
      context,
      request: onboardingRequest,
      cramKey: cramKey,
    );
    if (onboardingResponse == null || !onboardingResponse.isSuccessful) return;

    final authRequest = AtAuthRequest(
      onboardingResponse.atSign,
      rootDomain: onboardingRequest.rootDomain,
      atAuthKeys: onboardingResponse.atAuthKeys,
    );
    await _setupAtClient(authRequest, onboardingResponse);
  }

  Future<void> _loginWithApkam() async {
    final request = await AtSignSelectionDialog.show(context);
    if (request == null) return;

    final enrollmentResponse = await ApkamActivationDialog.show(
      context,
      atSign: request.atSign,
      rootDomain: request.rootDomain,
      appName: kNamespace,
      deviceName: 'device-${DateTime.now().millisecondsSinceEpoch}',
      namespaces: const {kNamespace: 'rw'},
    );

    if (enrollmentResponse == null || enrollmentResponse.atAuthKeys == null) {
      throw AtAuthenticationException('APKAM enrollment failed');
    }

    final authRequest = AtAuthRequest(
      request.atSign,
      rootDomain: request.rootDomain,
      atAuthKeys: enrollmentResponse.atAuthKeys,
    );

    final response = await PkamDialog.show(
      context,
      request: authRequest,
      backupKeys: [KeychainAtKeysIo()],
    );

    if (response == null || !response.isSuccessful) return;
    await _setupAtClient(authRequest, response);
  }

  Future<void> _loginWithAtKeysFile() async {
    final fileAtKeysIo = await AtKeysFileDialog.show(context);
    if (fileAtKeysIo == null) return;

    final fileName = p.basenameWithoutExtension(fileAtKeysIo.filePath!(''));
    final atSign = _normalizeAtSign(fileName.split('_').first);

    final authRequest = AtAuthRequest(
      atSign,
      rootDomain: AtRootDomain.atsignDomain,
      atKeysIo: fileAtKeysIo,
    );

    final response = await PkamDialog.show(
      context,
      request: authRequest,
      backupKeys: [KeychainAtKeysIo()],
    );

    if (response == null || !response.isSuccessful) return;
    await _setupAtClient(authRequest, response);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Welcome to atPlatform Chat')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                FilledButton(
                  onPressed: _busy ? null : () => _runAuth(_loginFromKeychain),
                  child: const Text('1) Login from Keychain'),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed:
                      _busy ? null : () => _runAuth(_onboardNewAtSign),
                  child: const Text('2) Onboard New atSign (Registrar)'),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: _busy ? null : () => _runAuth(_loginWithApkam),
                  child: const Text('3) APKAM Enrollment (New Device)'),
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed:
                      _busy ? null : () => _runAuth(_loginWithAtKeysFile),
                  child: const Text('4) Login via .atKeys File'),
                ),
                const SizedBox(height: 12),
                if (_busy)
                  const Center(child: CircularProgressIndicator()),
                const SizedBox(height: 16),
                const Text(
                  'This app stores and syncs chat data only as AtKeys in namespace '
                  '`chatapp`.',
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class ChatHomeScreen extends StatefulWidget {
  const ChatHomeScreen({super.key});

  @override
  State<ChatHomeScreen> createState() => _ChatHomeScreenState();
}

class _ChatHomeScreenState extends State<ChatHomeScreen> {
  final KeychainStorage _keychainStorage = KeychainStorage();
  final TextEditingController _peerController = TextEditingController();
  final TextEditingController _messageController = TextEditingController();

  StreamSubscription<AtNotification>? _notificationSubscription;
  bool _busy = false;
  List<ChatMessage> _messages = const [];

  AtClient get _atClient => AtClientManager.getInstance().atClient;

  String get _currentAtSign => _atClient.getCurrentAtSign() ?? '';

  @override
  void initState() {
    super.initState();
    _startNotificationListener();
  }

  @override
  void dispose() {
    _notificationSubscription?.cancel();
    _peerController.dispose();
    _messageController.dispose();
    super.dispose();
  }

  void _startNotificationListener() {
    _notificationSubscription?.cancel();
    final regex = '.*${ChatKeyConventions.messagePrefix}.*\\.$kNamespace.*';
    _notificationSubscription = _atClient.notificationService
        .subscribe(regex: regex, shouldDecrypt: true)
        .listen((_) {
      if (_peerController.text.trim().isNotEmpty) {
        _loadConversation();
      }
    });
  }

  Future<void> _setBusy(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendMessage() async {
    final rawPeer = _peerController.text.trim();
    final text = _messageController.text.trim();
    if (rawPeer.isEmpty || text.isEmpty) return;

    final peerAtSign = _normalizeAtSign(rawPeer);
    final id = DateTime.now().millisecondsSinceEpoch.toString();
    final payload = ChatMessage(
      id: id,
      text: text,
      fromAtSign: _currentAtSign,
      toAtSign: peerAtSign,
      createdAt: DateTime.now().toUtc(),
    );

    final key = ChatKeyConventions.sharedMessageKey(
      peerAtSign: peerAtSign,
      messageId: payload.id,
    );

    await _atClient.put(
      key,
      jsonEncode(payload.toJson()),
      putRequestOptions: PutRequestOptions()..useRemoteAtServer = true,
    );

    await _atClient.notificationService.notify(
      NotificationParams.forUpdate(key, value: jsonEncode(payload.toJson())),
      waitForFinalDeliveryStatus: false,
    );

    _messageController.clear();
    await _loadConversation();
  }

  Future<void> _loadConversation() async {
    final rawPeer = _peerController.text.trim();
    if (rawPeer.isEmpty) return;

    final peerAtSign = _normalizeAtSign(rawPeer);

    final received = await _atClient.getAtKeys(
      sharedBy: peerAtSign,
      useRemoteAtServer: true,
    );
    final sent = await _atClient.getAtKeys(
      sharedWith: peerAtSign,
      useRemoteAtServer: true,
    );

    final all = <AtKey>[
      ...received.where((k) => k.key.startsWith(ChatKeyConventions.messagePrefix)),
      ...sent.where((k) => k.key.startsWith(ChatKeyConventions.messagePrefix)),
    ];

    final unique = <String, ChatMessage>{};
    for (final atKey in all) {
      final value = await _atClient.get(
        atKey,
        getRequestOptions: GetRequestOptions()
          ..useRemoteAtServer = true
          ..bypassCache = true,
      );
      if (value.value == null) continue;
      final dynamic decoded = jsonDecode(value.value as String);
      final msg = ChatMessage.fromJson(decoded as Map<String, dynamic>);
      unique[msg.id] = msg;
    }

    final ordered = unique.values.toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));

    if (!mounted) return;
    setState(() => _messages = ordered);
  }

  Future<void> _switchAtSign() async {
    final all = await _keychainStorage.getAllAtsigns();
    if (all.isEmpty) {
      throw Exception('No atSigns in keychain to switch to');
    }

    final request = await AtSignSelectionDialog.show(
      context,
      existingAtSigns: all,
    );
    if (request == null) return;

    final authRequest = AtAuthRequest(
      request.atSign,
      rootDomain: request.rootDomain,
      atKeysIo: KeychainAtKeysIo(),
    );

    final response = await PkamDialog.show(
      context,
      request: authRequest,
      backupKeys: [KeychainAtKeysIo()],
    );
    if (response == null || !response.isSuccessful) return;

    final supportDir = await getApplicationSupportDirectory();
    final prefs = AtClientPreference()
      ..rootDomain = request.rootDomain.rootDomain
      ..rootPort = request.rootDomain.rootPort
      ..namespace = kNamespace
      ..hiveStoragePath = supportDir.path
      ..commitLogPath = supportDir.path;

    await AtClientManager.getInstance().setCurrentAtSign(
      response.atSign,
      kNamespace,
      prefs,
      enrollmentId: response.enrollmentId,
      atChops: response.atChops,
      atLookUp: response.atLookUp,
    );

    _messages = const [];
    _startNotificationListener();
    if (mounted) setState(() {});
  }

  Future<void> _logout() async {
    AtClientManager.getInstance().reset();
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const AuthScreen()),
    );
  }

  Future<void> _deleteCurrentAtSignFromDevice() async {
    final atSign = _currentAtSign;
    if (atSign.isEmpty) return;
    await _keychainStorage.removeAtsignFromKeychain(atSign);
    AtClientManager.getInstance().reset();
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const AuthScreen()),
    );
  }

  Future<void> _exportAtKeys() async {
    final atSign = _currentAtSign;
    if (atSign.isEmpty) throw Exception('No active atSign');

    final outputPath = await FilePicker.platform.saveFile(
      dialogTitle: 'Export atKeys file',
      fileName: '${atSign}_key.atKeys',
      type: FileType.custom,
      allowedExtensions: const ['atKeys'],
    );
    if (outputPath == null) return;

    final finalPath = outputPath.endsWith('.atKeys')
        ? outputPath
        : '$outputPath.atKeys';

    final keys = await _keychainStorage.getAtsign(atSign);
    if (keys == null) throw Exception('No keychain keys found for $atSign');

    final fileAtKeysIo = FileAtKeysIo(filePath: (_) => finalPath);
    await fileAtKeysIo.write(atSign, keys);

    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('Exported keys to $finalPath')));
  }

  Future<void> _clearAllAtsigns() async {
    await _keychainStorage.deleteAllAtKeysData();
    AtClientManager.getInstance().reset();
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const AuthScreen()),
    );
  }

  Future<void> _showAccountMenu() async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (context) {
        return SafeArea(
          child: Wrap(
            children: [
              ListTile(
                leading: const Icon(Icons.swap_horiz),
                title: const Text('Switch atSign'),
                onTap: () async {
                  Navigator.of(context).pop();
                  await _setBusy(_switchAtSign);
                },
              ),
              ListTile(
                leading: const Icon(Icons.logout),
                title: const Text('Logout'),
                onTap: () async {
                  Navigator.of(context).pop();
                  await _setBusy(_logout);
                },
              ),
              ListTile(
                leading: const Icon(Icons.download),
                title: const Text('Export atKeys'),
                onTap: () async {
                  Navigator.of(context).pop();
                  await _setBusy(_exportAtKeys);
                },
              ),
              ListTile(
                leading: const Icon(Icons.delete_outline),
                title: const Text('Delete current atSign from device'),
                onTap: () async {
                  Navigator.of(context).pop();
                  await _setBusy(_deleteCurrentAtSignFromDevice);
                },
              ),
              ListTile(
                leading: const Icon(Icons.warning_amber_rounded),
                title: const Text('Clear all keychain atSigns'),
                onTap: () async {
                  Navigator.of(context).pop();
                  await _setBusy(_clearAllAtsigns);
                },
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('atPlatform Chat • $_currentAtSign'),
        actions: [
          IconButton(
            onPressed: _busy ? null : _showAccountMenu,
            icon: const Icon(Icons.manage_accounts),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _peerController,
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      labelText: 'Peer atSign (e.g. @bob)',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _busy ? null : () => _setBusy(_loadConversation),
                  child: const Text('Load'),
                ),
              ],
            ),
          ),
          Expanded(
            child: _messages.isEmpty
                ? const Center(
                    child: Text(
                      'No messages yet. Enter a peer atSign and press Load.',
                    ),
                  )
                : ListView.builder(
                    itemCount: _messages.length,
                    itemBuilder: (context, index) {
                      final msg = _messages[index];
                      final fromMe = msg.fromAtSign == _currentAtSign;
                      return ListTile(
                        title: Text(msg.text),
                        subtitle: Text(
                          '${msg.fromAtSign} → ${msg.toAtSign} • '
                          '${msg.createdAt.toLocal()}',
                        ),
                        trailing: fromMe ? const Icon(Icons.send) : null,
                      );
                    },
                  ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _messageController,
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      labelText: 'Message',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _busy ? null : () => _setBusy(_sendMessage),
                  child: const Text('Send'),
                ),
              ],
            ),
          ),
          if (_busy)
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: LinearProgressIndicator(),
            ),
        ],
      ),
    );
  }
}

class ChatMessage {
  final String id;
  final String text;
  final String fromAtSign;
  final String toAtSign;
  final DateTime createdAt;

  const ChatMessage({
    required this.id,
    required this.text,
    required this.fromAtSign,
    required this.toAtSign,
    required this.createdAt,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'text': text,
        'from': fromAtSign,
        'to': toAtSign,
        'createdAt': createdAt.toIso8601String(),
      };

  static ChatMessage fromJson(Map<String, dynamic> json) {
    return ChatMessage(
      id: json['id'] as String,
      text: json['text'] as String,
      fromAtSign: json['from'] as String,
      toAtSign: json['to'] as String,
      createdAt: DateTime.parse(json['createdAt'] as String),
    );
  }
}
