// Loads data from mobile_server.py and sends entries there for office approval.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final f = await localFile('session.json');
    if (await f.exists()) {
      final d = jsonDecode(await f.readAsString());
      serverBase = d['address'] ?? '';
      authToken = d['token'] ?? '';
      repName = d['name'] ?? '';
      repUser = d['user'] ?? '';
    } else {
      final a = await localFile('address.txt');
      if (await a.exists()) serverBase = await a.readAsString();
    }
  } catch (_) {
    // No saved login: the login screen opens.
  }
  try {
    docDir = (await getApplicationDocumentsDirectory()).path;
    loadEntries();
    purgeOldOrders();
  } catch (e) {
    loadError = '$e';
  }
  try {
    final f = await localFile('sync.json');
    if (await f.exists()) load(jsonDecode(await f.readAsString()));
  } catch (_) {
    // Unreadable saved data: start empty and sync again.
  }
  runApp(const SalesApp());
}

class Customer {
  const Customer(this.name, this.place, this.outstanding,
      [this.code = '',
      this.gst = '',
      this.phones = const [],
      this.address = '']);
  final String name, place, code, gst, address;
  final List<String> phones;
  final double outstanding;
}

var routes = <String, List<Customer>>{};
var syncedOn = '';
var docDir = '';
var loadError = '';

class Entry {
  String id =
      '${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(1 << 32)}';
  String created = DateTime.now().toIso8601String();
  bool sent = false;
  String sentOn = '';
  String rep = repUser;
  String status = 'new'; // set by the office: new, entered or rejected
  bool get open => status == 'new';
  String get label => !sent
      ? 'Not sent'
      : open
          ? 'Sent, waiting for office'
          : status == 'entered'
              ? 'Entered in office'
              : 'Rejected by office';

  void restore(dynamic m) {
    id = m['id'];
    created = m['created'];
    sent = m['sent'];
    sentOn = m['sentOn'] ?? '';
    rep = m['rep'] ?? '';
    status = m['status'];
  }

  Map<String, dynamic> wrap(String type, Map<String, dynamic> data) => {
        'id': id,
        'created': created,
        'sent': sent,
        'sentOn': sentOn,
        'rep': rep,
        'status': status,
        'type': type,
        'data': data,
      };
}

// Unsent orders stay on the phone this many days, then show a warning.
const maxUnsentDays = 4;

String dayOf(DateTime d) => d.toIso8601String().substring(0, 10);

// Orders uploaded on an earlier day are cleared. Unsent ones are never removed.
void purgeOldOrders() {
  final today = dayOf(DateTime.now());
  final before = orders.length;
  orders.removeWhere((o) => o.sent && o.sentOn != today);
  if (orders.length != before) saveEntries();
}

List<Map<String, dynamic>> allEntries() => [
      for (final o in orders) o.toJson(),
      for (final r in receipts) r.toJson(),
      for (final d in damages) d.toJson(),
    ];

void saveEntries() {
  // Stop rather than overwrite a saved file that could not be read.
  if (loadError.isNotEmpty) throw StateError('Saved entries unreadable');
  final tmp = File('$docDir/entries.tmp');
  tmp.writeAsStringSync(jsonEncode(allEntries()), flush: true);
  tmp.renameSync('$docDir/entries.json');
}

void loadEntries() {
  final f = File('$docDir/entries.json');
  if (!f.existsSync()) return;
  for (final m in jsonDecode(f.readAsStringSync())) {
    final d = m['data'];
    if (m['type'] == 'order') {
      orders.add(Order(d['customer'], Map<String, int>.from(d['qty']),
          saved: (d['total'] as num).toDouble(),
          partyCode: d['partyCode'] ?? '',
          savedLines: d['lines'])
        ..restore(m));
    } else if (m['type'] == 'receipt') {
      receipts.add(Receipt(d['customer'], (d['amount'] as num).toDouble(),
          d['details'], d['receiptNo'])
        ..restore(m));
    } else {
      damages.add(
          Damage(d['customer'], d['item'], d['qty'], d['remark'])..restore(m));
    }
  }
}

Future<File> localFile(String name) async =>
    File('${(await getApplicationDocumentsDirectory()).path}/$name');

void load(dynamic data) {
  final newRoutes = <String, List<Customer>>{};
  final newBills = <String, List<(int, double, String)>>{};
  final newDays = <String, int>{};
  final newItems = <String, double>{};
  final newCodes = <String, String>{};
  final newMrp = <String, double>{};
  final newStock = <String, double>{};
  final names = <String>{};
  final today = DateTime.now();
  for (final p in data['parties']) {
    final place = '${p['place']}';
    var name = place.isEmpty ? '${p['name']}' : '${p['name']}, $place';
    if (!names.add(name)) name = '$name [${p['code']}]';
    final route = '${p['route']}'.isEmpty ? 'No route' : '${p['route']}';
    newRoutes
        .putIfAbsent(route, () => [])
        .add(Customer(name, place, (p['outstanding'] as num).toDouble(),
            '${p['code']}', '${p['gst'] ?? ''}',
            [for (final x in p['phones'] ?? []) '$x'], '${p['address'] ?? ''}'));
    newDays[name] = (p['credit_days'] as num).toInt();
    newBills[name] = [
      for (final b in p['open_bills'])
        (
          today.difference(DateTime.parse(b['date'])).inDays,
          (b['amount'] as num).toDouble(),
          '${b['bill_no'] ?? ''}'
        ),
    ];
  }
  for (final i in data['items']) {
    var name = '${i['name']}';
    if (newItems.containsKey(name)) name = '$name [${i['code']}]';
    newItems[name] = (i['rate'] as num).toDouble();
    newCodes[name] = '${i['code']}';
    newMrp[name] = (i['mrp'] as num).toDouble();
    newStock[name] = (i['stock'] as num).toDouble();
  }
  for (final list in newRoutes.values) {
    list.sort((a, b) => a.name.compareTo(b.name));
  }
  routes = newRoutes;
  bills = newBills;
  creditDays = newDays;
  items = newItems;
  itemCodes = newCodes;
  itemMrp = newMrp;
  itemStock = newStock;
  syncedOn = '${data['date']}';
}

var items = <String, double>{};
var itemCodes = <String, String>{};
var itemMrp = <String, double>{};
var itemStock = <String, double>{};
var serverBase = '';
var authToken = '';
var repName = '';
var repUser = '';

Future<void> saveSession() async => (await localFile('session.json')).writeAsString(
    jsonEncode({'address': serverBase, 'token': authToken, 'name': repName, 'user': repUser}));

class Order extends Entry {
  Order(this.customer, this.qty,
      {double? saved, this.partyCode = '', List<dynamic>? savedLines})
      : total = saved ?? orderTotal(qty),
        lines = savedLines ??
            [
              for (final e in qty.entries)
                {
                  'code': itemCodes[e.key] ?? '',
                  'name': e.key,
                  'qty': e.value,
                  'rate': items[e.key] ?? 0,
                },
            ];
  final String partyCode;
  final List<dynamic> lines;
  Map<String, dynamic> toJson() => wrap('order', {
        'customer': customer,
        'partyCode': partyCode,
        'qty': qty,
        'total': total,
        'lines': lines,
      });
  final String customer;
  final Map<String, int> qty;
  final double total;
}

double orderTotal(Map<String, int> qty) =>
    qty.entries.fold(0, (sum, e) => sum + (items[e.key] ?? 0) * e.value);

class Receipt extends Entry {
  Map<String, dynamic> toJson() => wrap('receipt', {
        'customer': customer,
        'amount': amount,
        'details': details,
        'receiptNo': receiptNo,
      });
  Receipt(this.customer, this.amount, this.details, this.receiptNo);
  final String customer, details, receiptNo;
  final double amount;
  bool get pending => details.startsWith('Cheque');
}

double pendingCheques(Customer c) => receipts
    .where((r) => r.customer == c.name && r.pending && r.open)
    .fold(0.0, (sum, r) => sum + r.amount);

final receipts = <Receipt>[];

double balance(Customer c) => receipts
    .where((r) => r.customer == c.name && !r.pending && r.open)
    .fold(c.outstanding, (sum, r) => sum - r.amount);

class Damage extends Entry {
  Map<String, dynamic> toJson() => wrap('damage', {
        'customer': customer,
        'item': item,
        'qty': qty,
        'remark': remark,
      });
  Damage(this.customer, this.item, this.qty, this.remark);
  final String customer, item, remark;
  final int qty;
}

final damages = <Damage>[];

final orders = <Order>[];

var bills = <String, List<(int, double, String)>>{};
var creditDays = <String, int>{};

// Cash is set against the oldest bill first. Pending cheques are not counted.
({int limit, List<String> lines, double total}) overdueInfo(Customer c) {
  final limit = creditDays[c.name] ?? 0;
  var paid = c.outstanding - balance(c);
  final sorted = [...?bills[c.name]]..sort((a, b) => b.$1.compareTo(a.$1));
  final lines = <String>[];
  var total = 0.0;
  for (final (age, amount, _) in sorted) {
    final used = paid < amount ? paid : amount;
    paid -= used;
    final due = amount - used;
    if (limit > 0 && age > limit && due > 0.005) {
      total += due;
      lines.add('Now $age days: ${money(due)}');
    }
  }
  return (limit: limit, lines: lines, total: total);
}

void warnOverdue(BuildContext context, Customer c) {
  final info = overdueInfo(c);
  final messenger = ScaffoldMessenger.of(context)..clearSnackBars();
  if (info.lines.isEmpty) return;
  messenger.showSnackBar(SnackBar(
    duration: const Duration(seconds: 8),
    showCloseIcon: true,
    backgroundColor: Colors.red.shade800,
    content: Text('Credit days exceeded (limit ${info.limit} days)\n'
        '${info.lines.join('\n')}\nTotal overdue: ${money(info.total)}\n'
        'Total outstanding: ${money(balance(c))}'),
  ));
}

String money(double v) => '₹${v.toStringAsFixed(2)}';

class SalesApp extends StatelessWidget {
  const SalesApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Field Sales',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorSchemeSeed: const Color(0xFF3F51B5),
          scaffoldBackgroundColor: const Color(0xFFF3F5FA),
          appBarTheme: const AppBarTheme(
            backgroundColor: Color(0xFFF3F5FA),
            surfaceTintColor: Colors.transparent,
            centerTitle: false,
          ),
        ),
        home: authToken.isEmpty ? const LoginPage() : const HomePage(),
      );
}

void open(BuildContext context, Widget page) => Navigator.push(
    context, MaterialPageRoute(builder: (_) => page));

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  late final address = TextEditingController(text: serverBase);
  final user = TextEditingController();
  final pin = TextEditingController();
  String? error;
  bool busy = false;

  @override
  void dispose() {
    address.dispose();
    user.dispose();
    pin.dispose();
    super.dispose();
  }

  Future<void> login() async {
    setState(() {
      busy = true;
      error = null;
    });
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final base = address.text.trim().replaceAll(RegExp(r'/+$'), '');
      final request = await client.postUrl(Uri.parse('$base/login'));
      final payload = utf8.encode(
          jsonEncode({'username': user.text.trim(), 'pin': pin.text.trim()}));
      request.headers.contentLength = payload.length;
      request.headers.set('Content-Type', 'application/json');
      request.add(payload);
      final response =
          await request.close().timeout(const Duration(seconds: 20));
      final text = await response.transform(utf8.decoder).join();
      if (response.statusCode == 401) {
        error = '${jsonDecode(text)['error'] ?? 'Wrong user name or PIN'}';
      } else if (response.statusCode != 200) {
        error = 'Server error. Check the office PC window.';
      } else {
        final d = jsonDecode(text);
        final u = '${d['username']}';
        final all = [...orders, ...receipts, ...damages];
        if (all.any((e) => !e.sent && e.rep.isNotEmpty && e.rep != u)) {
          error = 'This phone holds entries of another rep that are not '
              'uploaded. That rep must log in and upload them first.';
        } else {
          if (all.any((e) => e.rep.isNotEmpty && e.rep != u)) {
            orders.clear();
            receipts.clear();
            damages.clear();
            saveEntries();
          }
          authToken = '${d['token']}';
          repName = '${d['name']}';
          repUser = u;
          serverBase = base;
          await saveSession();
          if (!mounted) return;
          Navigator.pushReplacement(
              context, MaterialPageRoute(builder: (_) => const HomePage()));
          return;
        }
      }
    } catch (_) {
      error = 'Could not reach the office PC. Check Wi-Fi and the address.';
    } finally {
      client.close(force: true);
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              const SizedBox(height: 60),
              Text('Field Sales',
                  style: Theme.of(context).textTheme.headlineLarge),
              const SizedBox(height: 32),
              TextField(
                controller: address,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                    labelText: 'Office address (http://...:8765)'),
              ),
              TextField(
                controller: user,
                autocorrect: false,
                decoration: const InputDecoration(labelText: 'User name'),
              ),
              TextField(
                controller: pin,
                obscureText: true,
                keyboardType: TextInputType.number,
                onSubmitted: (_) => busy ? null : login(),
                decoration: InputDecoration(labelText: 'PIN', errorText: error),
              ),
              const SizedBox(height: 24),
              FilledButton(
                  onPressed: busy ? null : login,
                  child: Text(busy ? 'Please wait...' : 'Log in')),
              const SizedBox(height: 12),
              const Text('Your user name and PIN come from the office. '
                  'You need the office Wi-Fi to log in.'),
            ],
          ),
        ),
      );
}

bool isToday(Entry e) => e.created.startsWith(dayOf(DateTime.now()));

String qtyText(num v) => v == v.roundToDouble() ? '${v.toInt()}' : v.toStringAsFixed(1);

Widget panel(BuildContext context,
    {required Widget child,
    VoidCallback? onTap,
    EdgeInsets padding = const EdgeInsets.all(16)}) {
  final line = Theme.of(context).colorScheme.outlineVariant;
  return Container(
    margin: const EdgeInsets.fromLTRB(16, 6, 16, 6),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: line),
    ),
    child: Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Padding(padding: padding, child: child),
      ),
    ),
  );
}

Widget stat(BuildContext context, IconData icon, String label, String value) =>
    Expanded(
      child: panel(
        context,
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 8),
            Text(value,
                style: const TextStyle(
                    fontSize: 18, fontWeight: FontWeight.w700)),
            Text(label),
          ],
        ),
      ),
    );

List<Widget> billTiles(Customer c) {
  final list = [...?bills[c.name]]..sort((a, b) => b.$1.compareTo(a.$1));
  final limit = creditDays[c.name] ?? 0;
  if (list.isEmpty) return const [];
  return [
    const Padding(
      padding: EdgeInsets.only(top: 12, bottom: 4),
      child: Text('Open bills, oldest first',
          style: TextStyle(fontWeight: FontWeight.w600)),
    ),
    for (final (age, amount, ref) in list)
      ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        title: Text(ref.isEmpty ? 'Bill' : ref),
        subtitle: Text('$age days old'),
        trailing: Text(
          money(amount),
          style: TextStyle(
            fontWeight: FontWeight.w600,
            color: limit > 0 && age > limit ? Colors.red.shade800 : null,
          ),
        ),
      ),
    const Divider(),
  ];
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int tab = 0;

  @override
  Widget build(BuildContext context) {
    final pages = <Widget>[
      DashboardPage(onSync: () => setState(() => tab = 3)),
      const CustomersTab(),
      const ReportsPage(),
      const SyncPage(),
    ];
    return Scaffold(
      body: pages[tab],
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (i) => setState(() => tab = i),
        destinations: const [
          NavigationDestination(
              icon: Icon(Icons.today_outlined),
              selectedIcon: Icon(Icons.today),
              label: 'Today'),
          NavigationDestination(
              icon: Icon(Icons.storefront_outlined),
              selectedIcon: Icon(Icons.storefront),
              label: 'Customers'),
          NavigationDestination(
              icon: Icon(Icons.bar_chart_outlined),
              selectedIcon: Icon(Icons.bar_chart),
              label: 'Reports'),
          NavigationDestination(
              icon: Icon(Icons.sync_outlined),
              selectedIcon: Icon(Icons.sync),
              label: 'Sync'),
        ],
      ),
    );
  }
}

class DashboardPage extends StatelessWidget {
  const DashboardPage({required this.onSync, super.key});
  final VoidCallback onSync;

  @override
  Widget build(BuildContext context) {
    final todayOrders = orders.where(isToday).toList();
    final todayReceipts = receipts.where(isToday).toList();
    final todayDamages = damages.where(isToday).toList();
    final visited = <String>{
      for (final o in todayOrders) o.customer,
      for (final r in todayReceipts) r.customer,
      for (final d in todayDamages) d.customer,
    };
    final waiting =
        [...orders, ...receipts, ...damages].where((e) => !e.sent).length;
    final now = DateTime.now();
    return Scaffold(
      appBar: AppBar(title: const Text('Today')),
      body: ListView(
        children: [
          panel(
            context,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (repName.isNotEmpty) Text('Hello, $repName'),
                Text('${now.day}/${now.month}/${now.year}',
                    style: const TextStyle(
                        fontSize: 22, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(syncedOn.isEmpty
                    ? 'No data yet. Open the Sync tab.'
                    : 'Office data of $syncedOn'),
              ],
            ),
          ),
          Row(children: [
            stat(context, Icons.receipt_long, 'Orders',
                '${todayOrders.length}  ${money(todayOrders.fold(0.0, (t, o) => t + o.total))}'),
            stat(context, Icons.payments, 'Collected',
                money(todayReceipts.fold(0.0, (t, r) => t + r.amount))),
          ]),
          Row(children: [
            stat(context, Icons.storefront, 'Customers visited',
                '${visited.length}'),
            stat(context, Icons.broken_image, 'Damage entries',
                '${todayDamages.length}'),
          ]),
          if (waiting > 0)
            panel(
              context,
              child: Row(children: [
                const Icon(Icons.cloud_upload_outlined),
                const SizedBox(width: 12),
                Expanded(child: Text('$waiting entries are not uploaded yet')),
                FilledButton.tonal(onPressed: onSync, child: const Text('Sync')),
              ]),
            ),
        ],
      ),
    );
  }
}

String? tabRoute;
var tabQuery = '';

class CustomersTab extends StatefulWidget {
  const CustomersTab({super.key});
  @override
  State<CustomersTab> createState() => _CustomersTabState();
}

class _CustomersTabState extends State<CustomersTab> {
  late final search = TextEditingController(text: tabQuery);

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<void> openCustomer(Customer c) async {
    await Navigator.push(
        context, MaterialPageRoute(builder: (_) => CustomerPage(c)));
    if (mounted) setState(() {});
  }

  Future<void> openPage(Customer c, Widget page) async {
    warnOverdue(context, c);
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    if (mounted) setState(() {});
  }

  Widget act(String label, bool done, VoidCallback onTap) => Expanded(
        child: Padding(
          padding: const EdgeInsets.only(right: 6),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 10),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: done
                    ? Theme.of(context).colorScheme.primaryContainer
                    : Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                    color: Theme.of(context).colorScheme.outlineVariant),
              ),
              child: Text(label,
                  style: const TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w600)),
            ),
          ),
        ),
      );

  Widget card(Customer c) {
    final info = overdueInfo(c);
    final hasOrder = orders.any((o) => isToday(o) && o.customer == c.name);
    final hasPay = receipts.any((r) => isToday(r) && r.customer == c.name);
    final hasDamage = damages.any((d) => isToday(d) && d.customer == c.name);
    return panel(
      context,
      onTap: () => openCustomer(c),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Expanded(
              child: Text(c.name,
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w700)),
            ),
            Text(money(balance(c)),
                style: const TextStyle(fontWeight: FontWeight.w700)),
          ]),
          if (c.place.isNotEmpty) Text(c.place),
          Text(c.gst.isEmpty ? 'Unregistered' : 'GST ${c.gst}',
              style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
          if (c.phones.isNotEmpty)
            Text(c.phones.join('  |  '),
                style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
          if (info.total > 0)
            Text('Overdue ${money(info.total)}',
                style: TextStyle(
                    color: Colors.red.shade800, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Row(children: [
            act('Order', hasOrder, () => openPage(c, OrderPage(c))),
            act('Collection', hasPay, () => openPage(c, CollectPage(c))),
            act('Damage', hasDamage, () => openPage(c, DamagePage(c))),
            act('Ledger', false, () => openPage(c, LedgerPage(c))),
          ]),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (tabRoute != null && !routes.containsKey(tabRoute)) tabRoute = null;
    final names = routes.keys.toList()..sort();
    final all = <Customer>[
      for (final e in routes.entries)
        if (tabRoute == null || e.key == tabRoute) ...e.value,
    ];
    final q = tabQuery.trim().toLowerCase();
    final shown =
        q.isEmpty ? all : all.where((c) => c.name.toLowerCase().contains(q)).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Customers')),
      body: routes.isEmpty
          ? const Center(child: Text('No data yet. Open the Sync tab and download.'))
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                  child: PopupMenuButton<String>(
                    tooltip: 'Choose route',
                    onSelected: (v) =>
                        setState(() => tabRoute = v.isEmpty ? null : v),
                    itemBuilder: (_) => [
                      const PopupMenuItem(value: '', child: Text('All routes')),
                      for (final n in names)
                        PopupMenuItem(value: n, child: Text(n)),
                    ],
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                            color: Theme.of(context).colorScheme.outlineVariant),
                      ),
                      child: Row(children: [
                        const Icon(Icons.route),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(tabRoute ?? 'All routes',
                              style: const TextStyle(
                                  fontWeight: FontWeight.w600)),
                        ),
                        const Icon(Icons.arrow_drop_down),
                      ]),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                  child: TextField(
                    controller: search,
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search),
                      hintText: 'Search customer (${shown.length})',
                      filled: true,
                      fillColor: Colors.white,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: BorderSide.none,
                      ),
                    ),
                    onChanged: (v) => setState(() => tabQuery = v),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: shown.length,
                    itemBuilder: (_, i) => card(shown[i]),
                  ),
                ),
              ],
            ),
    );
  }
}

class CustomerPage extends StatefulWidget {
  const CustomerPage(this.customer, {super.key});
  final Customer customer;
  @override
  State<CustomerPage> createState() => _CustomerPageState();
}

class _CustomerPageState extends State<CustomerPage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) warnOverdue(context, widget.customer);
    });
  }

  Future<void> go(Widget page) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    if (mounted) setState(() {});
  }

  Widget action(IconData icon, String title, Widget page) => panel(
        context,
        onTap: () => go(page),
        child: Row(children: [
          Icon(icon, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 16),
          Expanded(
              child: Text(title,
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w600))),
          const Icon(Icons.chevron_right),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final c = widget.customer;
    final info = overdueInfo(c);
    final mine = <Entry>[
      ...orders.where((o) => isToday(o) && o.customer == c.name),
      ...receipts.where((r) => isToday(r) && r.customer == c.name),
      ...damages.where((d) => isToday(d) && d.customer == c.name),
    ];
    String describe(Entry e) => e is Order
        ? 'Order ${money(e.total)}'
        : e is Receipt
            ? '${e.pending ? 'Cheque' : 'Cash'} ${money(e.amount)}'
            : e is Damage
                ? 'Damage: ${e.item} x ${e.qty}'
                : '';
    return Scaffold(
      appBar: AppBar(title: Text(c.name)),
      body: ListView(
        children: [
          panel(
            context,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (c.place.isNotEmpty) Text(c.place),
                if (c.address.isNotEmpty) Text(c.address),
                Text(c.gst.isEmpty ? 'Unregistered' : 'GST ${c.gst}'),
                if (c.phones.isNotEmpty) Text('Phone: ${c.phones.join(', ')}'),
                const SizedBox(height: 8),
                Text('Outstanding ${money(balance(c))}',
                    style: const TextStyle(
                        fontSize: 22, fontWeight: FontWeight.w700)),
                if (info.total > 0)
                  Text('Overdue ${money(info.total)} (limit ${info.limit} days)',
                      style: TextStyle(
                          color: Colors.red.shade800,
                          fontWeight: FontWeight.w600)),
                if (pendingCheques(c) > 0)
                  Text('Cheques pending ${money(pendingCheques(c))}'),
              ],
            ),
          ),
          action(Icons.add_shopping_cart, 'New order', OrderPage(c)),
          action(Icons.payments, 'Collect payment', CollectPage(c)),
          action(Icons.broken_image, 'Damage entry', DamagePage(c)),
          action(Icons.menu_book, 'Ledger', LedgerPage(c)),
          if (mine.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
              child: Text('Today with this customer',
                  style: Theme.of(context).textTheme.titleSmall),
            ),
          for (final e in mine)
            ListTile(title: Text(describe(e)), subtitle: Text(e.label)),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

class ReportsPage extends StatelessWidget {
  const ReportsPage({super.key});

  Widget item(BuildContext context, IconData icon, String title, String sub,
          Widget page) =>
      panel(
        context,
        onTap: () =>
            Navigator.push(context, MaterialPageRoute(builder: (_) => page)),
        child: Row(children: [
          Icon(icon, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w600)),
                Text(sub),
              ],
            ),
          ),
          const Icon(Icons.chevron_right),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final totalOs = routes.values
        .expand((l) => l)
        .fold(0.0, (t, c) => t + balance(c));
    return Scaffold(
      appBar: AppBar(title: const Text('Reports')),
      body: ListView(
        children: [
          item(context, Icons.receipt_long, 'Order register',
              '${orders.length} on this phone', const OrdersPage()),
          item(context, Icons.payments, 'Collection register',
              '${receipts.length} entries', const ReceiptsPage()),
          item(context, Icons.broken_image, 'Damage register',
              '${damages.length} entries', const DamagesPage()),
          item(context, Icons.account_balance_wallet, 'Outstanding report',
              'Total ${money(totalOs)}', const OutstandingPage()),
        ],
      ),
    );
  }
}

class OutstandingPage extends StatefulWidget {
  const OutstandingPage({super.key});
  @override
  State<OutstandingPage> createState() => _OutstandingPageState();
}

class _OutstandingPageState extends State<OutstandingPage> {
  String? route;

  @override
  Widget build(BuildContext context) {
    final list = [
      for (final e in routes.entries)
        if (route == null || e.key == route) ...e.value,
    ].where((c) => balance(c).abs() > 0.005).toList()
      ..sort((a, b) => balance(b).compareTo(balance(a)));
    final total = list.fold(0.0, (t, c) => t + balance(c));
    return Scaffold(
      appBar: AppBar(title: const Text('Outstanding')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: DropdownButton<String?>(
              isExpanded: true,
              value: routes.containsKey(route) ? route : null,
              items: [
                const DropdownMenuItem<String?>(
                    value: null, child: Text('All routes')),
                for (final n in routes.keys.toList()..sort())
                  DropdownMenuItem<String?>(value: n, child: Text(n)),
              ],
              onChanged: (v) => setState(() => route = v),
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: list.length,
              itemBuilder: (_, i) => ListTile(
                title: Text(list[i].name),
                trailing: Text(money(balance(list[i])),
                    style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
            ),
          ),
          Container(
            color: Colors.white,
            padding: const EdgeInsets.all(16),
            child: SafeArea(
              top: false,
              child: Row(children: [
                const Expanded(
                    child: Text('Total outstanding',
                        style: TextStyle(fontWeight: FontWeight.w700))),
                Text(money(total),
                    style: const TextStyle(
                        fontSize: 18, fontWeight: FontWeight.w700)),
              ]),
            ),
          ),
        ],
      ),
    );
  }
}

String bytesText(int n) => n < 1024
    ? '$n B'
    : n < 1024 * 1024
        ? '${(n / 1024).toStringAsFixed(0)} KB'
        : '${(n / 1048576).toStringAsFixed(1)} MB';

class SyncPage extends StatefulWidget {
  const SyncPage({super.key});
  @override
  State<SyncPage> createState() => _SyncPageState();
}

class _SyncPageState extends State<SyncPage> {
  late final address = TextEditingController(text: serverBase);
  bool busy = false;
  double? progress; // null while waiting or when the size is not known
  String detail = '';
  String status = loadError.isNotEmpty
      ? 'Saved entries could not be read: $loadError'
      : syncedOn.isEmpty
          ? 'Not downloaded yet'
          : 'Data of $syncedOn';

  @override
  void dispose() {
    address.dispose();
    super.dispose();
  }

  int get waiting =>
      [...orders, ...receipts, ...damages].where((e) => !e.sent).length;

  String get base => address.text.trim().replaceAll(RegExp(r'/+$'), '');

  void show(String text, {double? bar, String info = ''}) {
    if (mounted) {
      setState(() {
        status = text;
        progress = bar;
        detail = info;
      });
    }
  }

  Future<void> logout() async {
    final unsent =
        [...orders, ...receipts, ...damages].where((e) => !e.sent).length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Log out?'),
        content: Text(unsent > 0
            ? '$unsent entries are not uploaded. They stay on this phone and only $repName can upload them.'
            : 'You will need your PIN to log in again.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Stay')),
          TextButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Log out')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    authToken = '';
    repName = '';
    repUser = '';
    await saveSession();
    if (!mounted) return;
    Navigator.pushAndRemoveUntil(context,
        MaterialPageRoute(builder: (_) => const LoginPage()), (_) => false);
  }

  Future<void> upload() async {
    final list = allEntries().where((e) => e['status'] == 'new').toList();
    if (list.isEmpty) {
      show('Nothing to upload.');
      return;
    }
    setState(() => busy = true);
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    String result;
    try {
      final payload = utf8.encode(jsonEncode({'entries': list}));
      final up = await client.postUrl(Uri.parse('$base/upload'));
      up.headers.set('X-Token', authToken);
      up.headers.set('Content-Type', 'application/json');
      up.headers.contentLength = payload.length;
      var sent = 0;
      final clock = Stopwatch()..start();
      while (sent < payload.length) {
        final end = min(sent + 16384, payload.length);
        up.add(payload.sublist(sent, end));
        await up.flush();
        sent = end;
        if (clock.elapsedMilliseconds > 100 || sent == payload.length) {
          clock.reset();
          show('Uploading ${list.length} entries...',
              bar: sent / payload.length,
              info:
                  '${bytesText(sent)} of ${bytesText(payload.length)} (${(100 * sent / payload.length).round()}%)');
        }
      }
      show('Waiting for the office PC...',
          info: '${bytesText(payload.length)} sent');
      final reply = await up.close().timeout(const Duration(minutes: 2));
      final text = await reply.transform(utf8.decoder).join();
      if (reply.statusCode != 200) {
        throw HttpException(reply.statusCode == 401
            ? 'Login no longer valid. Log out and log in again.'
            : 'Upload failed (${reply.statusCode})');
      }
      final statuses = jsonDecode(text)['statuses'];
      for (final Entry e in [...orders, ...receipts, ...damages]) {
        final st = statuses[e.id];
        if (st != null) {
          if (!e.sent) e.sentOn = dayOf(DateTime.now());
          e.sent = true;
          e.status = st;
        }
      }
      purgeOldOrders();
      saveEntries();
      serverBase = base;
      await saveSession();
      result = 'Uploaded ${list.length} entries';
    } catch (e) {
      result = e is HttpException
          ? e.message
          : 'Could not upload. Check Wi-Fi and the address.\n$e';
    } finally {
      client.close(force: true);
    }
    if (mounted) {
      setState(() => busy = false);
      show(result, bar: null);
    }
  }

  Future<void> download() async {
    setState(() => busy = true);
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    String result;
    try {
      show('Waiting for the office PC...');
      final request = await client.getUrl(Uri.parse('$base/sync'));
      request.headers.set('X-Token', authToken);
      final response =
          await request.close().timeout(const Duration(minutes: 3));
      if (response.statusCode == 401) {
        throw HttpException('Login no longer valid. Log out and log in again.');
      }
      if (response.statusCode != 200) {
        throw HttpException('Server error. Check the office PC window.');
      }
      final total = response.contentLength;
      final bytes = BytesBuilder(copy: false);
      final clock = Stopwatch()..start();
      await for (final chunk in response.timeout(const Duration(seconds: 60))) {
        bytes.add(chunk);
        if (clock.elapsedMilliseconds > 100) {
          clock.reset();
          show('Downloading...',
              bar: total > 0 ? bytes.length / total : null,
              info: total > 0
                  ? '${bytesText(bytes.length)} of ${bytesText(total)} (${(100 * bytes.length / total).round()}%)'
                  : '${bytesText(bytes.length)} downloaded');
        }
      }
      show('Saving...', bar: 1, info: '${bytesText(bytes.length)} downloaded');
      final body = utf8.decode(bytes.takeBytes());
      load(jsonDecode(body));
      await (await localFile('sync.json')).writeAsString(body);
      serverBase = base;
      await saveSession();
      final count = routes.values.fold(0, (n, l) => n + l.length);
      result = 'Downloaded $count parties and ${items.length} items';
    } catch (e) {
      result = e is HttpException
          ? e.message
          : 'Could not download. Check Wi-Fi and the address.\n$e';
    } finally {
      client.close(force: true);
    }
    if (mounted) {
      setState(() => busy = false);
      show(result, bar: null);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Sync')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text('Logged in as $repName',
                style: const TextStyle(fontWeight: FontWeight.w600)),
            TextField(
              controller: address,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                  labelText: 'Office address (changes if the office PC changes)'),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: busy ? null : upload,
              icon: const Icon(Icons.upload),
              label: Text('Upload entries ($waiting not sent)'),
            ),
            const SizedBox(height: 8),
            FilledButton.tonalIcon(
              onPressed: busy ? null : download,
              icon: const Icon(Icons.download),
              label: const Text('Download parties, bills and items'),
            ),
            const SizedBox(height: 20),
            if (busy) LinearProgressIndicator(value: progress),
            if (detail.isNotEmpty && busy)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(detail),
              ),
            const SizedBox(height: 8),
            Text(status),
            const SizedBox(height: 32),
            OutlinedButton(
                onPressed: busy ? null : logout, child: const Text('Log out')),
          ],
        ),
      );
}

class OrderPage extends StatefulWidget {
  const OrderPage(this.customer, {this.editing, super.key});
  final Customer customer;
  final Order? editing;
  @override
  State<OrderPage> createState() => _OrderPageState();
}

class _OrderPageState extends State<OrderPage> {
  final qty = <String, int>{};
  String query = '';

  @override
  void initState() {
    super.initState();
    final old = widget.editing;
    if (old != null) qty.addAll(old.qty);
  }

  Future<void> delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Delete this order?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Keep')),
          TextButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    orders.remove(widget.editing);
    saveEntries();
    Navigator.pop(context);
  }

  void change(String item, int by) => setState(() {
        final n = (qty[item] ?? 0) + by;
        if (n > 0) {
          qty[item] = n;
        } else {
          qty.remove(item);
        }
      });

  void save() {
    final fresh = Order(widget.customer.name, Map.of(qty),
        partyCode: widget.customer.code);
    final old = widget.editing;
    final at = old == null ? -1 : orders.indexOf(old);
    if (old != null && at >= 0) {
      fresh.id = old.id;
      fresh.created = old.created;
      orders[at] = fresh;
    } else {
      orders.add(fresh);
    }
    saveEntries();
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Order saved')));
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(widget.customer.name),
          actions: [
            if (widget.editing != null)
              IconButton(
                tooltip: 'Delete order',
                icon: const Icon(Icons.delete),
                onPressed: delete,
              ),
          ],
        ),
        body: Builder(builder: (context) {
          final q = query.trim().toLowerCase();
          final shown = q.isEmpty
              ? qty.keys.toList()
              : items.keys
                  .where((n) => n.toLowerCase().contains(q))
                  .take(100)
                  .toList();
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(12),
                child: TextField(
                  decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Search item (clear to see the order)'),
                  onChanged: (v) => setState(() => query = v),
                ),
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: shown.length,
                  itemBuilder: (_, n) {
                    final name = shown[n];
                    return ListTile(
                      title: Text(name),
                      subtitle: Text('Rate ${money(items[name] ?? 0)}   MRP ${money(itemMrp[name] ?? 0)}   Stock ${qtyText(itemStock[name] ?? 0)}'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'Remove one',
                            icon: const Icon(Icons.remove),
                            onPressed: () => change(name, -1),
                          ),
                          Text('${qty[name] ?? 0}'),
                          IconButton(
                            tooltip: 'Add one',
                            icon: const Icon(Icons.add),
                            onPressed: () => change(name, 1),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          );
        }),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: FilledButton(
              onPressed: qty.isEmpty ? null : save,
              child: Text('Save order: ${money(orderTotal(qty))} + GST'),
            ),
          ),
        ),
      );
}

class OrdersPage extends StatefulWidget {
  const OrdersPage({super.key});
  @override
  State<OrdersPage> createState() => _OrdersPageState();
}

class _OrdersPageState extends State<OrdersPage> {
  @override
  void initState() {
    super.initState();
    purgeOldOrders();
  }

  bool old(Order o) =>
      DateTime.now().difference(DateTime.parse(o.created)).inDays >=
      maxUnsentDays;

  Future<void> openOrder(Order o) async {
    if (o.sent) {
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(o.customer),
          content: Text(
              '${o.qty.entries.map((e) => '${e.key} x ${e.value}').join('\n')}\n\n'
              'Total ${money(o.total)} + GST\n'
              'This order is already with the office. Changes can only be made on the PC.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c), child: const Text('Close'))
          ],
        ),
      );
      return;
    }
    await Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => OrderPage(
                Customer(o.customer, '', 0, o.partyCode),
                editing: o)));
    if (mounted) setState(() {});
  }

  Widget tile(Order o) => ListTile(
        title: Text(o.customer),
        subtitle: Text(o.qty.entries
                .map((e) => '${e.key} x ${e.value}')
                .join(', ') +
            '\n${o.label}${!o.sent && old(o) ? ' - OLD, upload or delete it' : ''}'),
        isThreeLine: true,
        trailing: Text(money(o.total)),
        onTap: () => openOrder(o),
      );

  @override
  Widget build(BuildContext context) {
    final waiting = orders.where((o) => !o.sent).toList();
    final sentToday = orders.where((o) => o.sent).toList();
    double sum(List<Order> l) => l.fold(0.0, (t, o) => t + o.total);
    return Scaffold(
      appBar: AppBar(title: const Text('Saved orders')),
      body: orders.isEmpty
          ? const Center(
              child: Text('No orders yet. Open a customer to add one.'))
          : ListView(
              children: [
                ListTile(
                  title: Text('Not uploaded: ${waiting.length} orders'),
                  subtitle: const Text('Tap an order to change or delete it.'),
                  trailing: Text(money(sum(waiting))),
                ),
                for (final o in waiting) tile(o),
                const Divider(),
                ListTile(
                  title: Text('Uploaded today: ${sentToday.length} orders'),
                  subtitle: const Text('Cleared tomorrow. Changes only on the PC.'),
                  trailing: Text(money(sum(sentToday))),
                ),
                for (final o in sentToday) tile(o),
              ],
            ),
    );
  }
}

class CollectPage extends StatefulWidget {
  const CollectPage(this.customer, {super.key});
  final Customer customer;
  @override
  State<CollectPage> createState() => _CollectPageState();
}

class _CollectPageState extends State<CollectPage> {
  final amount = TextEditingController();
  final number = TextEditingController();
  final bank = TextEditingController();
  final receiptNo = TextEditingController();
  bool cheque = false;
  DateTime date = DateTime.now();
  String? error;

  @override
  void dispose() {
    amount.dispose();
    number.dispose();
    bank.dispose();
    receiptNo.dispose();
    super.dispose();
  }

  String get day => '${date.day}/${date.month}/${date.year}';

  Future<void> pickDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: date,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
    );
    if (d != null && mounted) setState(() => date = d);
  }

  void save() {
    final v = double.tryParse(amount.text.trim());
    if (v == null || !v.isFinite || v <= 0) {
      setState(() => error = 'Enter an amount above zero');
      return;
    }
    if (cheque &&
        (number.text.trim().isEmpty || bank.text.trim().isEmpty)) {
      setState(() => error = 'Enter the cheque number and bank');
      return;
    }
    final no = cheque ? '' : receiptNo.text.trim();
    if (!cheque && no.isEmpty) {
      setState(() => error = 'Give a cash receipt and enter its number');
      return;
    }
    if (!cheque &&
        receipts.any((r) => r.receiptNo.toLowerCase() == no.toLowerCase())) {
      setState(() => error = 'Receipt number $no is already used');
      return;
    }
    final details = cheque
        ? 'Cheque no. ${number.text.trim()}\nBank: ${bank.text.trim()}\nCheque date: $day'
        : 'Cash, receipt no. $no';
    receipts.add(Receipt(widget.customer.name, v, details, no));
    saveEntries();
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Collection saved')));
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.customer.name)),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text('Outstanding: ${money(balance(widget.customer))}'),
            ...billTiles(widget.customer),
            SwitchListTile(
              title: const Text('Paid by cheque'),
              value: cheque,
              onChanged: (v) => setState(() => cheque = v),
            ),
            TextField(
              controller: amount,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Amount'),
            ),
            if (!cheque)
              TextField(
                controller: receiptNo,
                decoration: const InputDecoration(
                    labelText: 'Cash receipt number'),
              ),
            if (cheque) ...[
              TextField(
                controller: number,
                decoration:
                    const InputDecoration(labelText: 'Cheque number'),
              ),
              TextField(
                controller: bank,
                decoration: const InputDecoration(labelText: 'Bank'),
              ),
              TextButton(
                onPressed: pickDate,
                child: Text('Cheque date: $day'),
              ),
            ],
            if (error != null)
              Text(error!,
                  style: TextStyle(
                      color: Theme.of(context).colorScheme.error)),
            const SizedBox(height: 16),
            FilledButton(
                onPressed: save, child: const Text('Save collection')),
          ],
        ),
      );
}

class ReceiptsPage extends StatelessWidget {
  const ReceiptsPage({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Collections')),
        body: receipts.isEmpty
            ? const Center(child: Text('No collections yet.'))
            : ListView(
                children: [
                  for (final r in receipts)
                    ListTile(
                      title: Text(r.customer),
                      subtitle: Text(
                          '${r.details}${r.pending && r.open ? '\nStatus: Pending' : ''}\n${r.label}'),
                      trailing: Text(money(r.amount)),
                    ),
                ],
              ),
      );
}

class DamagePage extends StatefulWidget {
  const DamagePage(this.customer, {super.key});
  final Customer customer;
  @override
  State<DamagePage> createState() => _DamagePageState();
}

class _DamagePageState extends State<DamagePage> {
  final qty = TextEditingController();
  final remark = TextEditingController();
  String? item;
  String? error;

  @override
  void dispose() {
    qty.dispose();
    remark.dispose();
    super.dispose();
  }

  void save() {
    final n = int.tryParse(qty.text.trim());
    if (n == null || n <= 0) {
      setState(() => error = 'Enter a whole quantity above zero');
      return;
    }
    final picked = item;
    if (picked == null) {
      setState(() => error = 'Pick an item from the list first');
      return;
    }
    damages.add(Damage(widget.customer.name, picked, n, remark.text.trim()));
    saveEntries();
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Damage entry saved')));
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.customer.name)),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Autocomplete<String>(
              optionsBuilder: (v) => v.text.trim().isEmpty
                  ? const Iterable<String>.empty()
                  : items.keys
                      .where((n) => n
                          .toLowerCase()
                          .contains(v.text.trim().toLowerCase()))
                      .take(50),
              onSelected: (v) => item = v,
              fieldViewBuilder: (_, controller, focus, submit) => TextField(
                controller: controller,
                focusNode: focus,
                onChanged: (_) => item = null,
                decoration:
                    const InputDecoration(labelText: 'Search and pick item'),
              ),
            ),
            TextField(
              controller: qty,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                  labelText: 'Damaged quantity', errorText: error),
            ),
            TextField(
              controller: remark,
              decoration:
                  const InputDecoration(labelText: 'Remark (optional)'),
            ),
            const SizedBox(height: 16),
            FilledButton(
                onPressed: save, child: const Text('Save damage entry')),
          ],
        ),
      );
}

class DamagesPage extends StatelessWidget {
  const DamagesPage({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Damage entries')),
        body: damages.isEmpty
            ? const Center(child: Text('No damage entries yet.'))
            : ListView(
                children: [
                  for (final d in damages)
                    ListTile(
                      title: Text(d.customer),
                      subtitle: Text(
                          '${d.item}${d.remark.isEmpty ? '' : '\n${d.remark}'}\n${d.label}'),
                      trailing: Text('Qty ${d.qty}'),
                    ),
                ],
              ),
      );
}

class LedgerPage extends StatefulWidget {
  const LedgerPage(this.customer, {super.key});
  final Customer customer;
  @override
  State<LedgerPage> createState() => _LedgerPageState();
}

class _LedgerPageState extends State<LedgerPage> {
  Map<String, dynamic>? data;
  String? error;
  bool loading = false;

  @override
  void initState() {
    super.initState();
    fetch();
  }

  Future<void> fetch() async {
    if (serverBase.isEmpty || authToken.isEmpty) {
      setState(() => error = 'Log in and sync on the office Wi-Fi first.');
      return;
    }
    setState(() {
      loading = true;
      error = null;
    });
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final code = Uri.encodeQueryComponent(widget.customer.code);
      final request =
          await client.getUrl(Uri.parse('$serverBase/ledger?code=$code'));
      request.headers.set('X-Token', authToken);
      final response =
          await request.close().timeout(const Duration(seconds: 90));
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode == 200) {
        data = jsonDecode(body);
      } else if (response.statusCode == 401) {
        error = 'Login no longer valid. Log out and log in again.';
      } else {
        error = 'Server error. Check the office PC window.';
      }
    } catch (_) {
      error = 'Could not reach the office PC.';
    } finally {
      client.close(force: true);
    }
    if (mounted) setState(() => loading = false);
  }

  String day(String iso) {
    final p = iso.split('-');
    return p.length == 3 && p[0].length == 4
        ? '${p[2]}/${p[1]}/${p[0].substring(2)}'
        : iso;
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.customer;
    final office = data?['balance'] as num?;
    final lines = [...?(data?['entries'] as List?)].reversed.toList();
    final mine = receipts.where((r) => r.customer == c.name && r.open);
    return Scaffold(
      appBar: AppBar(
        title: Text('${c.name} ledger'),
        actions: [
          IconButton(
              tooltip: 'Refresh',
              icon: const Icon(Icons.refresh),
              onPressed: loading ? null : fetch),
        ],
      ),
      body: ListView(
        children: [
          if (loading) const LinearProgressIndicator(),
          panel(
            context,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (office != null)
                  Text(
                      'Office books: ${money(office.abs().toDouble())} ${office >= 0 ? 'D' : 'C'}'
                      '${data?['as_of'] == null ? '' : ' on ${day('${data?['as_of']}')}'}'),
                Text('Outstanding with phone entries: ${money(balance(c))}',
                    style: const TextStyle(
                        fontSize: 18, fontWeight: FontWeight.w700)),
                if (error != null)
                  Text(error!,
                      style: TextStyle(color: Colors.red.shade800)),
                if (data?['note'] != null) Text('${data?['note']}'),
              ],
            ),
          ),
          if (mine.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
              child: Text('On this phone, not yet in the office books',
                  style: Theme.of(context).textTheme.titleSmall),
            ),
          for (final r in mine)
            ListTile(
              dense: true,
              title: Text(r.details.replaceAll('\n', ', ')),
              subtitle: Text(r.label),
              trailing: Text(money(r.amount),
                  style: TextStyle(color: Colors.blue.shade800)),
            ),
          for (final e in lines)
            ListTile(
              dense: true,
              title: Text(
                  '${e['text'] ?? ''}'.isEmpty ? '${e['ref'] ?? ''}' : '${e['text']}'),
              subtitle: Text('${day('${e['date']}')}   ${e['type'] ?? ''}'
                  '${e['pdc'] == 1 ? '   (cheque not yet passed)' : ''}'),
              trailing: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    ((e['debit'] ?? 0) as num) > 0
                        ? '${money(((e['debit']) as num).toDouble())} D'
                        : '${money(((e['credit'] ?? 0) as num).toDouble())} C',
                    style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: ((e['debit'] ?? 0) as num) > 0
                            ? Colors.red.shade800
                            : Colors.blue.shade800),
                  ),
                  if (e['balance'] != null)
                    Text(
                        '${money(((e['balance']) as num).abs().toDouble())} ${((e['balance']) as num) >= 0 ? 'D' : 'C'}',
                        style: const TextStyle(fontSize: 12)),
                ],
              ),
            ),
          const Padding(
            padding: EdgeInsets.all(20),
            child: Center(child: Text('** CONFIRM BALANCE WITH OFFICE **')),
          ),
        ],
      ),
    );
  }
}
