// Loads data from mobile_server.py and sends entries there for office approval.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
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
  const Customer(this.name, this.place, this.outstanding, [this.code = '']);
  final String name, place, code;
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
    status = m['status'];
  }

  Map<String, dynamic> wrap(String type, Map<String, dynamic> data) => {
        'id': id,
        'created': created,
        'sent': sent,
        'sentOn': sentOn,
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
  final newBills = <String, List<(int, double)>>{};
  final newDays = <String, int>{};
  final newItems = <String, double>{};
  final newCodes = <String, String>{};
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
            '${p['code']}'));
    newDays[name] = (p['credit_days'] as num).toInt();
    newBills[name] = [
      for (final b in p['open_bills'])
        (
          today.difference(DateTime.parse(b['date'])).inDays,
          (b['amount'] as num).toDouble()
        ),
    ];
  }
  for (final i in data['items']) {
    var name = '${i['name']}';
    if (newItems.containsKey(name)) name = '$name [${i['code']}]';
    newItems[name] = (i['rate'] as num).toDouble();
    newCodes[name] = '${i['code']}';
  }
  for (final list in newRoutes.values) {
    list.sort((a, b) => a.name.compareTo(b.name));
  }
  routes = newRoutes;
  bills = newBills;
  creditDays = newDays;
  items = newItems;
  itemCodes = newCodes;
  syncedOn = '${data['date']}';
}

var items = <String, double>{};
var itemCodes = <String, String>{};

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

var bills = <String, List<(int, double)>>{};
var creditDays = <String, int>{};

// Cash is set against the oldest bill first. Pending cheques are not counted.
void warnOverdue(BuildContext context, Customer c) {
  final limit = creditDays[c.name] ?? 0;
  var paid = c.outstanding - balance(c);
  final sorted = [...?bills[c.name]]..sort((a, b) => b.$1.compareTo(a.$1));
  final lines = <String>[];
  var total = 0.0;
  for (final (age, amount) in sorted) {
    final used = paid < amount ? paid : amount;
    paid -= used;
    final due = amount - used;
    if (limit > 0 && age > limit && due > 0.005) {
      total += due;
      lines.add('Now $age days: ${money(due)}');
    }
  }
  final messenger = ScaffoldMessenger.of(context)..clearSnackBars();
  if (lines.isEmpty) return;
  messenger.showSnackBar(SnackBar(
    duration: const Duration(seconds: 8),
    showCloseIcon: true,
    backgroundColor: Colors.red.shade800,
    content: Text('Credit days exceeded (limit $limit days)\n'
        '${lines.join('\n')}\nTotal overdue: ${money(total)}\n'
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
        theme: ThemeData(colorSchemeSeed: const Color(0xFF00695C)),
        home: const LoginPage(),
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
  final user = TextEditingController();
  final pass = TextEditingController();
  String? error;

  @override
  void dispose() {
    user.dispose();
    pass.dispose();
    super.dispose();
  }

  void login() {
    if (user.text.trim() == 'rep' && pass.text == '1234') {
      Navigator.pushReplacement(
          context, MaterialPageRoute(builder: (_) => const HomePage()));
    } else {
      setState(() => error = 'Use user name rep and password 1234');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              const SizedBox(height: 80),
              Text('Field Sales',
                  style: Theme.of(context).textTheme.headlineLarge),
              const SizedBox(height: 32),
              TextField(
                controller: user,
                decoration: const InputDecoration(labelText: 'User name'),
              ),
              TextField(
                controller: pass,
                obscureText: true,
                onSubmitted: (_) => login(),
                decoration: InputDecoration(
                    labelText: 'Password', errorText: error),
              ),
              const SizedBox(height: 24),
              FilledButton(onPressed: login, child: const Text('Log in')),
              const SizedBox(height: 12),
              const Text('Demo login: rep / 1234'),
            ],
          ),
        ),
      );
}

class HomePage extends StatelessWidget {
  const HomePage({super.key});

  Widget tile(BuildContext context, IconData icon, String title,
          Widget page) =>
      Card(
        child: ListTile(
          leading: Icon(icon),
          title: Text(title),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => open(context, page),
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Home')),
        body: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            tile(context, Icons.map, 'Routes and customers',
                const RoutesPage()),
            tile(context, Icons.receipt_long, 'Saved orders',
                const OrdersPage()),
            tile(context, Icons.payments, 'Collections',
                const ReceiptsPage()),
            tile(context, Icons.broken_image, 'Damage entries',
                const DamagesPage()),
            tile(context, Icons.sync, 'Sync', const SyncPage()),
          ],
        ),
      );
}

class RoutesPage extends StatelessWidget {
  const RoutesPage({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Routes')),
        body: ListView(
          children: [
            for (final r in routes.entries)
              ListTile(
                leading: const Icon(Icons.route),
                title: Text(r.key),
                subtitle: Text('Customers: ${r.value.length}'),
                onTap: () => open(context, CustomersPage(r.key, r.value)),
              ),
          ],
        ),
      );
}

class CustomersPage extends StatefulWidget {
  const CustomersPage(this.route, this.customers, {super.key});
  final String route;
  final List<Customer> customers;
  @override
  State<CustomersPage> createState() => _CustomersPageState();
}

class _CustomersPageState extends State<CustomersPage> {
  String query = '';

  @override
  Widget build(BuildContext context) {
    final list = widget.customers
        .where((c) => c.name.toLowerCase().contains(query.toLowerCase()))
        .toList();
    return Scaffold(
      appBar: AppBar(title: Text(widget.route)),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Search customer'),
              onChanged: (v) => setState(() => query = v),
            ),
          ),
          Expanded(
            child: list.isEmpty
                ? const Center(child: Text('No customer matches. Check the spelling.'))
                : ListView(
                    children: [
                      for (final c in list)
                        ListTile(
                          title: Text(c.name),
                          subtitle: Text('${c.place}\nDue: ${money(balance(c))}'),
                          isThreeLine: true,
                          trailing: PopupMenuButton<String>(
                            tooltip: 'Customer actions',
                            onSelected: (v) async {
                              warnOverdue(context, c);
                              final Widget page = v == 'collect'
                                  ? CollectPage(c)
                                  : v == 'damage'
                                      ? DamagePage(c)
                                      : LedgerPage(c);
                              await Navigator.push(context,
                                  MaterialPageRoute(builder: (_) => page));
                              if (mounted) setState(() {});
                            },
                            itemBuilder: (_) => const [
                              PopupMenuItem(
                                  value: 'collect',
                                  child: Text('Collect payment')),
                              PopupMenuItem(
                                  value: 'damage',
                                  child: Text('Damage entry')),
                              PopupMenuItem(
                                  value: 'ledger', child: Text('View ledger')),
                            ],
                          ),
                          onTap: () {
                            warnOverdue(context, c);
                            open(context, OrderPage(c));
                          },
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

class SyncPage extends StatefulWidget {
  const SyncPage({super.key});
  @override
  State<SyncPage> createState() => _SyncPageState();
}

class _SyncPageState extends State<SyncPage> {
  final address = TextEditingController();
  final key = TextEditingController();
  bool busy = false;
  String status = loadError.isNotEmpty
      ? 'Saved entries could not be read: $loadError'
      : syncedOn.isEmpty
          ? 'Not synced yet'
          : 'Data of $syncedOn';

  @override
  void initState() {
    super.initState();
    localFile('address.txt').then((f) async {
      if (await f.exists()) {
        final saved = await f.readAsString();
        if (mounted && address.text.isEmpty) address.text = saved;
      }
    });
  }

  @override
  void dispose() {
    address.dispose();
    key.dispose();
    super.dispose();
  }

  Future<void> sync() async {
    setState(() {
      busy = true;
      status = 'Downloading...';
    });
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    String result;
    try {
      final base = address.text.trim().replaceAll(RegExp(r'/+$'), '');
      final waiting = allEntries().where((e) => e['status'] == 'new').toList();
      if (waiting.isNotEmpty) {
        final up = await client.postUrl(Uri.parse('$base/upload'));
        up.headers.set('X-Key', key.text.trim());
        up.add(utf8.encode(jsonEncode({'entries': waiting})));
        final reply = await up.close().timeout(const Duration(minutes: 1));
        final text = await reply.transform(utf8.decoder).join();
        if (reply.statusCode != 200) {
          throw HttpException(reply.statusCode == 401
              ? 'Wrong key'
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
      }
      final request = await client.getUrl(Uri.parse('$base/sync'));
      request.headers.set('X-Key', key.text.trim());
      final response =
          await request.close().timeout(const Duration(minutes: 3));
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode == 401) {
        result = 'Wrong key. Check the key on the office PC.';
      } else if (response.statusCode != 200) {
        result = 'Server error. Check the office PC window.';
      } else {
        load(jsonDecode(body));
        await (await localFile('sync.json')).writeAsString(body);
        await (await localFile('address.txt')).writeAsString(base);
        final count = routes.values.fold(0, (n, l) => n + l.length);
        result = 'Loaded $count parties and ${items.length} items';
      }
    } catch (e) {
      result = 'Could not sync. Check Wi-Fi and the address.\n$e';
    } finally {
      client.close(force: true);
    }
    if (mounted) {
      setState(() {
        busy = false;
        status = result;
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Sync')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextField(
              controller: address,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                  labelText: 'Phone address shown on the office PC'),
            ),
            TextField(
              controller: key,
              autocorrect: false,
              decoration: const InputDecoration(labelText: 'Key'),
            ),
            const SizedBox(height: 16),
            FilledButton(
                onPressed: busy ? null : sync, child: const Text('Sync now')),
            const SizedBox(height: 16),
            if (busy) const Center(child: CircularProgressIndicator()),
            Text(status),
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
                      subtitle: Text('Rate: ${money(items[name] ?? 0)}'),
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

class LedgerPage extends StatelessWidget {
  const LedgerPage(this.customer, {super.key});
  final Customer customer;

  @override
  Widget build(BuildContext context) {
    var running = customer.outstanding;
    final rows = <Widget>[
      ListTile(
        title: const Text('Outstanding at last sync'),
        trailing: Text(money(running)),
      ),
    ];
    for (final r
        in receipts.where((r) => r.customer == customer.name && r.open)) {
      if (!r.pending) running -= r.amount;
      rows.add(ListTile(
        title: Text(r.details),
        subtitle: Text(r.pending
            ? 'Pending clearance: ${money(r.amount)}'
            : 'Received ${money(r.amount)}'),
        trailing: Text(money(running)),
      ));
    }
    return Scaffold(
      appBar: AppBar(title: Text('${customer.name} ledger')),
      body: ListView(
        children: [
          ...rows,
          const Divider(),
          ListTile(
            title: const Text('Cheques pending'),
            trailing: Text(money(pendingCheques(customer))),
          ),
          ListTile(
            title: const Text('Balance due'),
            trailing: Text(money(running)),
          ),
        ],
      ),
    );
  }
}
