// Demo only: sample data, no server, no saving.
import 'package:flutter/material.dart';

void main() => runApp(const SalesApp());

class Customer {
  const Customer(this.name, this.place, this.outstanding);
  final String name, place;
  final double outstanding;
}

const routes = <String, List<Customer>>{
  'North route': [
    Customer('Sample Stores', 'Market Road', 4520),
    Customer('Demo Traders', 'Bus Stand', 0),
    Customer('Test Supermarket', 'Temple Junction', 12750),
  ],
  'South route': [
    Customer('Example Bakery', 'Beach Road', 830),
    Customer('Trial Agencies', 'Bridge End', 2100),
  ],
  'Town route': [
    Customer('Mock Mart', 'Main Street', 0),
  ],
};

const items = <String, double>{
  'Sample biscuit 100g': 10,
  'Demo soap 75g': 32.5,
  'Test tea 250g': 115,
  'Mock oil 1L': 148,
};

class Order {
  Order(this.customer, this.qty);
  final String customer;
  final Map<String, int> qty;
  double get total => orderTotal(qty);
}

double orderTotal(Map<String, int> qty) =>
    qty.entries.fold(0, (sum, e) => sum + items[e.key]! * e.value);

class Receipt {
  Receipt(this.customer, this.amount, this.details, this.receiptNo);
  final String customer, details, receiptNo;
  final double amount;
  bool get pending => details.startsWith('Cheque');
}

double pendingCheques(Customer c) => receipts
    .where((r) => r.customer == c.name && r.pending)
    .fold(0.0, (sum, r) => sum + r.amount);

final receipts = <Receipt>[];

double balance(Customer c) => receipts
    .where((r) => r.customer == c.name && !r.pending)
    .fold(c.outstanding, (sum, r) => sum - r.amount);

class Damage {
  Damage(this.customer, this.item, this.qty, this.remark);
  final String customer, item, remark;
  final int qty;
}

final damages = <Damage>[];

// Kept in memory only. Restarting the app clears it.
final orders = <Order>[];

// Sample bills: (age in days, amount). The real app will get these,
// and each party's credit days, from the desktop program.
const bills = <String, List<(int, double)>>{
  'Sample Stores': [(71, 3200), (10, 1320)],
  'Demo Traders': [],
  'Test Supermarket': [(95, 5000), (64, 2750), (10, 5000)],
  'Example Bakery': [(10, 830)],
  'Trial Agencies': [(60, 2100)],
};
const creditDays = <String, int>{'Trial Agencies': 45};

// Cash is set against the oldest bill first. Pending cheques are not counted.
void warnOverdue(BuildContext context, Customer c) {
  final limit = creditDays[c.name] ?? 60;
  var paid = c.outstanding - balance(c);
  final sorted = [...?bills[c.name]]..sort((a, b) => b.$1.compareTo(a.$1));
  final lines = <String>[];
  var total = 0.0;
  for (final (age, amount) in sorted) {
    final used = paid < amount ? paid : amount;
    paid -= used;
    final due = amount - used;
    if (age > limit && due > 0.005) {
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
  bool busy = false;
  String status = 'Not synced yet';

  Future<void> sync() async {
    setState(() {
      busy = true;
      status = 'Syncing (pretend)...';
    });
    await Future.delayed(const Duration(seconds: 2));
    if (!mounted) return;
    setState(() {
      busy = false;
      status = 'Demo sync finished. No data was sent.';
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Sync')),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (busy) const CircularProgressIndicator(),
              const SizedBox(height: 16),
              Text(status),
              const SizedBox(height: 16),
              FilledButton(
                  onPressed: busy ? null : sync,
                  child: const Text('Sync now')),
            ],
          ),
        ),
      );
}

class OrderPage extends StatefulWidget {
  const OrderPage(this.customer, {super.key});
  final Customer customer;
  @override
  State<OrderPage> createState() => _OrderPageState();
}

class _OrderPageState extends State<OrderPage> {
  final qty = <String, int>{};

  void change(String item, int by) => setState(() {
        final n = (qty[item] ?? 0) + by;
        if (n > 0) {
          qty[item] = n;
        } else {
          qty.remove(item);
        }
      });

  void save() {
    orders.add(Order(widget.customer.name, Map.of(qty)));
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Order saved')));
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.customer.name)),
        body: ListView(
          children: [
            for (final i in items.entries)
              ListTile(
                title: Text(i.key),
                subtitle: Text('Rate: ${money(i.value)}'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Remove one',
                      icon: const Icon(Icons.remove),
                      onPressed: () => change(i.key, -1),
                    ),
                    Text('${qty[i.key] ?? 0}'),
                    IconButton(
                      tooltip: 'Add one',
                      icon: const Icon(Icons.add),
                      onPressed: () => change(i.key, 1),
                    ),
                  ],
                ),
              ),
          ],
        ),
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

class OrdersPage extends StatelessWidget {
  const OrdersPage({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Saved orders')),
        body: orders.isEmpty
            ? const Center(child: Text('No orders yet. Open a customer to add one.'))
            : ListView(
                children: [
                  for (final o in orders)
                    ListTile(
                      title: Text(o.customer),
                      subtitle: Text(o.qty.entries
                          .map((e) => '${e.key} x ${e.value}')
                          .join(', ')),
                      trailing: Text(money(o.total)),
                    ),
                ],
              ),
      );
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
                      subtitle: Text(r.pending
                          ? '${r.details}\nStatus: Pending'
                          : r.details),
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
  String item = items.keys.first;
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
    damages.add(Damage(widget.customer.name, item, n, remark.text.trim()));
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
            DropdownButton<String>(
              isExpanded: true,
              value: item,
              items: [
                for (final i in items.keys)
                  DropdownMenuItem(value: i, child: Text(i)),
              ],
              onChanged: (v) => setState(() => item = v!),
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
                      subtitle: Text(d.remark.isEmpty
                          ? d.item
                          : '${d.item}\n${d.remark}'),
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
        title: const Text('Opening balance (sample)'),
        trailing: Text(money(running)),
      ),
    ];
    for (final r in receipts.where((r) => r.customer == customer.name)) {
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
