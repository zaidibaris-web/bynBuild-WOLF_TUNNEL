import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

const ch = MethodChannel('mytunnel/vpn');

void main() => runApp(const App());

class App extends StatelessWidget {
  const App({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'My Tunnel',
        theme: ThemeData(
            useMaterial3: true,
            colorSchemeSeed: const Color(0xFF1FA37A),
            brightness: Brightness.dark),
        builder: (c, w) =>
            Directionality(textDirection: TextDirection.rtl, child: w!),
        home: const Home(),
      );
}

class Server {
  String name;
  String config;
  Server(this.name, this.config);
  Map<String, dynamic> toJson() => {'n': name, 'c': config};
  factory Server.fromJson(Map<String, dynamic> j) =>
      Server(j['n'] as String, j['c'] as String);
  String get endpoint =>
      RegExp(r'Endpoint\s*=\s*(\S+)').firstMatch(config)?.group(1) ?? '';
}

String fmt(int b) {
  const u = ['B', 'KB', 'MB', 'GB', 'TB'];
  double v = b.toDouble();
  int i = 0;
  while (v >= 1024 && i < 4) {
    v /= 1024;
    i++;
  }
  return '${v.toStringAsFixed(i == 0 ? 0 : 2)} ${u[i]}';
}

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  List<Server> servers = [];
  int sel = 0;
  bool connected = false, busy = false;
  int rx = 0, tx = 0, rxSpeed = 0, txSpeed = 0;
  DateTime? start;
  Timer? timer;
  SharedPreferences? prefs;

  @override
  void initState() {
    super.initState();
    init();
    timer = Timer.periodic(const Duration(seconds: 1), (_) => tick());
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Future<void> init() async {
    prefs = await SharedPreferences.getInstance();
    final raw = prefs!.getString('servers');
    if (raw != null) {
      try {
        servers = (jsonDecode(raw) as List)
            .map((e) => Server.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();
      } catch (_) {}
    }
    sel = prefs!.getInt('sel') ?? 0;
    if (sel >= servers.length) sel = 0;
    try {
      connected = await ch.invokeMethod<bool>('status') ?? false;
      if (connected) start = DateTime.now();
    } catch (_) {}
    if (mounted) setState(() {});
  }

  void save() {
    prefs?.setString(
        'servers', jsonEncode(servers.map((e) => e.toJson()).toList()));
    prefs?.setInt('sel', sel);
  }

  void msg(String t) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(t)));
  }

  Future<void> tick() async {
    if (!connected || busy) return;
    try {
      final m = Map<String, dynamic>.from(await ch.invokeMethod('stats') as Map);
      final nrx = (m['rx'] as num).toInt();
      final ntx = (m['tx'] as num).toInt();
      if (!mounted) return;
      setState(() {
        if (m['up'] != true) {
          connected = false;
          start = null;
          rxSpeed = 0;
          txSpeed = 0;
        } else {
          rxSpeed = nrx >= rx ? nrx - rx : 0;
          txSpeed = ntx >= tx ? ntx - tx : 0;
          rx = nrx;
          tx = ntx;
        }
      });
    } catch (_) {}
  }

  Future<bool> hasInternet() async {
    try {
      final r = await InternetAddress.lookup('google.com')
          .timeout(const Duration(seconds: 5));
      return r.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  Future<void> toggle() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      if (connected) {
        await ch.invokeMethod('disconnect');
        connected = false;
        start = null;
        rxSpeed = 0;
        txSpeed = 0;
      } else {
        if (servers.isEmpty) {
          msg('أضف سيرفر أولاً');
          return;
        }
        if (!await hasInternet()) {
          msg('لا يوجد اتصال بالإنترنت');
          return;
        }
        await ch.invokeMethod('connect', servers[sel].config);
        connected = true;
        start = DateTime.now();
        rx = 0;
        tx = 0;
      }
    } on PlatformException catch (e) {
      msg(e.message ?? 'حدث خطأ');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> edit([int? i]) async {
    if (connected && (i == null ? false : i == sel)) {
      msg('افصل الاتصال أولاً');
      return;
    }
    final r = await Navigator.push<Server>(
        context,
        MaterialPageRoute(
            builder: (_) => EditPage(server: i == null ? null : servers[i])));
    if (r == null) return;
    setState(() {
      if (i == null) {
        servers.add(r);
        if (!connected) sel = servers.length - 1;
      } else {
        servers[i] = r;
      }
    });
    save();
  }

  Future<void> remove(int i) async {
    if (connected && i == sel) {
      msg('افصل الاتصال أولاً');
      return;
    }
    final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
              title: const Text('حذف السيرفر'),
              content: Text('هل تريد حذف "${servers[i].name}"؟'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(c, false),
                    child: const Text('إلغاء')),
                FilledButton(
                    onPressed: () => Navigator.pop(c, true),
                    child: const Text('حذف')),
              ],
            ));
    if (ok != true) return;
    setState(() {
      servers.removeAt(i);
      if (i < sel) sel--;
      if (sel >= servers.length) sel = servers.isEmpty ? 0 : servers.length - 1;
    });
    save();
  }

  String dur() {
    if (start == null) return '00:00:00';
    final d = DateTime.now().difference(start!);
    String t(int n) => n.toString().padLeft(2, '0');
    return '${t(d.inHours)}:${t(d.inMinutes % 60)}:${t(d.inSeconds % 60)}';
  }

  Widget statCard(IconData icon, String title, int total, int speed) => Expanded(
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(children: [
              Icon(icon, color: Theme.of(context).colorScheme.primary),
              const SizedBox(height: 6),
              Text(title),
              const SizedBox(height: 4),
              Text(fmt(total),
                  style: const TextStyle(
                      fontSize: 18, fontWeight: FontWeight.bold)),
              Text('${fmt(speed)}/s',
                  style: const TextStyle(fontSize: 12, color: Colors.grey)),
            ]),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final color = connected ? cs.primary : Colors.grey;
    return Scaffold(
      appBar: AppBar(title: const Text('My Tunnel'), centerTitle: true),
      floatingActionButton: FloatingActionButton.extended(
          onPressed: () => edit(),
          icon: const Icon(Icons.add),
          label: const Text('إضافة سيرفر')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 90),
        children: [
          const SizedBox(height: 12),
          Center(
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: toggle,
              child: Container(
                width: 150,
                height: 150,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: color, width: 5),
                  color: color.withOpacity(0.12),
                ),
                child: busy
                    ? const Center(child: CircularProgressIndicator())
                    : Icon(Icons.power_settings_new, size: 72, color: color),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Center(
              child: Text(connected ? 'متصل' : 'غير متصل',
                  style: TextStyle(
                      fontSize: 22, fontWeight: FontWeight.bold, color: color))),
          Center(
              child: Text(
                  connected
                      ? dur()
                      : (servers.isEmpty
                          ? 'لا يوجد سيرفرات'
                          : servers[sel].name),
                  style: const TextStyle(fontSize: 16, color: Colors.grey))),
          const SizedBox(height: 16),
          Row(children: [
            statCard(Icons.arrow_downward, 'تحميل', rx, rxSpeed),
            statCard(Icons.arrow_upward, 'رفع', tx, txSpeed),
          ]),
          const SizedBox(height: 12),
          const Text('السيرفرات',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          if (servers.isEmpty)
            const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: Text('اضغط "إضافة سيرفر" لإضافة سيرفرك')))
          else
            for (int i = 0; i < servers.length; i++)
              Card(
                color: i == sel ? cs.primaryContainer.withOpacity(0.35) : null,
                child: ListTile(
                  leading: Icon(
                      i == sel ? Icons.check_circle : Icons.circle_outlined,
                      color: i == sel ? cs.primary : null),
                  title: Text(servers[i].name),
                  subtitle: Text(servers[i].endpoint,
                      textDirection: TextDirection.ltr,
                      textAlign: TextAlign.right),
                  onTap: () {
                    if (connected) {
                      msg('افصل الاتصال أولاً');
                      return;
                    }
                    setState(() => sel = i);
                    save();
                  },
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(
                        icon: const Icon(Icons.edit),
                        onPressed: () => edit(i)),
                    IconButton(
                        icon: const Icon(Icons.delete),
                        onPressed: () => remove(i)),
                  ]),
                ),
              ),
        ],
      ),
    );
  }
}

class EditPage extends StatefulWidget {
  final Server? server;
  const EditPage({super.key, this.server});
  @override
  State<EditPage> createState() => _EditPageState();
}

class _EditPageState extends State<EditPage> {
  final formKey = GlobalKey<FormState>();
  final name = TextEditingController();
  final f = <String, TextEditingController>{
    'privatekey': TextEditingController(),
    'address': TextEditingController(),
    'dns': TextEditingController(text: '1.1.1.1'),
    'publickey': TextEditingController(),
    'presharedkey': TextEditingController(),
    'endpoint': TextEditingController(),
    'allowedips': TextEditingController(text: '0.0.0.0/0, ::/0'),
  };
  static final keyRe = RegExp(r'^[A-Za-z0-9+/]{43}=$');

  @override
  void initState() {
    super.initState();
    final s = widget.server;
    if (s != null) {
      name.text = s.name;
      parse(s.config);
    }
  }

  void parse(String t) {
    for (final raw in t.split('\n')) {
      final l = raw.trim();
      if (l.isEmpty || l.startsWith('#') || l.startsWith('[')) continue;
      final i = l.indexOf('=');
      if (i < 0) continue;
      final k = l.substring(0, i).trim().toLowerCase();
      final v = l.substring(i + 1).trim();
      if (f.containsKey(k)) f[k]!.text = v;
    }
  }

  Future<void> paste() async {
    final d = await Clipboard.getData('text/plain');
    final t = d?.text;
    if (!mounted) return;
    if (t == null || !t.contains('[Interface]')) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('الحافظة لا تحتوي إعداد WireGuard')));
      return;
    }
    setState(() => parse(t));
  }

  void save() {
    if (!formKey.currentState!.validate()) return;
    String g(String k) => f[k]!.text.trim();
    final b = StringBuffer()
      ..writeln('[Interface]')
      ..writeln('PrivateKey = ${g('privatekey')}')
      ..writeln('Address = ${g('address')}');
    if (g('dns').isNotEmpty) b.writeln('DNS = ${g('dns')}');
    b
      ..writeln()
      ..writeln('[Peer]')
      ..writeln('PublicKey = ${g('publickey')}');
    if (g('presharedkey').isNotEmpty) {
      b.writeln('PresharedKey = ${g('presharedkey')}');
    }
    b
      ..writeln('Endpoint = ${g('endpoint')}')
      ..writeln('AllowedIPs = ${g('allowedips')}')
      ..writeln('PersistentKeepalive = 25');
    Navigator.pop(context, Server(name.text.trim(), b.toString()));
  }

  Widget field(String k, String label,
      {bool req = true, bool key = false, String? hint}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextFormField(
        controller: f[k],
        textDirection: TextDirection.ltr,
        decoration: InputDecoration(
            labelText: label, hintText: hint, border: const OutlineInputBorder()),
        validator: (v) {
          final t = (v ?? '').trim();
          if (t.isEmpty) return req ? 'مطلوب' : null;
          if (key && !keyRe.hasMatch(t)) return 'مفتاح غير صالح';
          if (k == 'endpoint' && !t.contains(':')) return 'الصيغة host:port';
          return null;
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
          title: Text(widget.server == null ? 'إضافة سيرفر' : 'تعديل السيرفر')),
      body: Form(
        key: formKey,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          OutlinedButton.icon(
              onPressed: paste,
              icon: const Icon(Icons.paste),
              label: const Text('لصق إعداد كامل من الحافظة')),
          const SizedBox(height: 14),
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: TextFormField(
              controller: name,
              decoration: const InputDecoration(
                  labelText: 'اسم السيرفر', border: OutlineInputBorder()),
              validator: (v) =>
                  (v ?? '').trim().isEmpty ? 'مطلوب' : null,
            ),
          ),
          field('endpoint', 'عنوان السيرفر (Endpoint)', hint: '1.2.3.4:51820'),
          field('publickey', 'المفتاح العام للسيرفر (PublicKey)', key: true),
          field('privatekey', 'مفتاحك الخاص (PrivateKey)', key: true),
          field('address', 'عنوانك داخل الشبكة (Address)', hint: '10.0.0.2/32'),
          field('dns', 'DNS', req: false),
          field('presharedkey', 'PresharedKey (اختياري)', req: false, key: true),
          field('allowedips', 'AllowedIPs'),
          const SizedBox(height: 4),
          FilledButton.icon(
              onPressed: save,
              icon: const Icon(Icons.save),
              label: const Text('حفظ')),
        ]),
      ),
    );
  }
}
