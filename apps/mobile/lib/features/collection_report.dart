import 'dart:convert';
import 'dart:typed_data';

class CollectionTotals {
  const CollectionTotals({
    this.cash = 0,
    this.returned = 0,
    this.manual = 0,
    this.simulated = 0,
    this.entries = 0,
  });
  final int cash, returned, manual, simulated, entries;
  int get net => cash - returned + manual;
  CollectionTotals operator +(CollectionTotals other) => CollectionTotals(
    cash: cash + other.cash,
    returned: returned + other.returned,
    manual: manual + other.manual,
    simulated: simulated + other.simulated,
    entries: entries + other.entries,
  );
}

class CollectionReport {
  CollectionReport(Map<String, dynamic> data)
    : from = data['from'] as String,
      to = data['to'] as String,
      zone = data['zone'] as String {
    previousExpense = data['previousExpensePaise'] as int? ?? 0;
    for (final row
        in (data['outgoing'] as List? ?? []).cast<Map<String, dynamic>>()) {
      final category = row['category'] as String;
      final amount = row['amountPaise'] as int;
      outgoing.add((
        day: row['day'] as String,
        category: category,
        amount: amount,
        entries: row['entries'] as int,
      ));
      if (category == 'withdrawal') {
        withdrawn += amount;
      } else {
        expenses[category] = (expenses[category] ?? 0) + amount;
      }
    }
    for (final row in (data['rows'] as List).cast<Map<String, dynamic>>()) {
      final amounts = CollectionTotals(
        cash: row['cashPaise'] as int,
        returned: row['returnedPaise'] as int,
        manual: row['manualPaise'] as int,
        simulated: row['simulatedPaise'] as int,
        entries: row['entries'] as int,
      );
      final key = (code: row['code'] as String?, label: row['label'] as String);
      byCollector[key] =
          (byCollector[key] ?? const CollectionTotals()) + amounts;
      total = total + amounts;
      daily.add((
        day: row['day'] as String,
        label: key.label,
        amounts: amounts,
      ));
    }
  }
  final String from, to, zone;
  final expenses = <String, int>{};
  final outgoing = <({String day, String category, int amount, int entries})>[];
  int withdrawn = 0, previousExpense = 0;
  int get cost => expenses.values.fold(0, (a, b) => a + b);
  int get balance => total.net - cost;
  Uint8List expenseCsv() {
    final file = StringBuffer(
      'Branch day,Category,Entries,Expense INR,Withdrawal INR\r\n',
    );
    for (final row in outgoing) {
      final amount =
          '${row.amount ~/ 100}.${(row.amount % 100).toString().padLeft(2, "0")}';
      final category = RegExp(r'^[a-z]+$').hasMatch(row.category)
          ? row.category
          : 'other';
      file.write(
        '${row.day},$category,${row.entries},${category == "withdrawal" ? "0.00,$amount" : "$amount,0.00"}\r\n',
      );
    }
    return utf8.encode(file.toString());
  }

  final byCollector = <({String? code, String label}), CollectionTotals>{};
  final daily = <({String day, String label, CollectionTotals amounts})>[];
  CollectionTotals total = const CollectionTotals();

  Uint8List csv() {
    final output = StringBuffer(
      'Branch day,Collector,Entries,Cash INR,Refunds INR,Net manual UPI INR,Net excluding simulator INR,Net simulated INR\r\n',
    );
    String money(int n) =>
        "${n < 0 ? '-' : ''}${n.abs() ~/ 100}.${(n.abs() % 100).toString().padLeft(2, '0')}";
    for (final row in daily) {
      final v = row.amounts;
      final label = row.label.replaceAll('"', '""');
      final safe = RegExp(r'^[a-zA-Z]').hasMatch(label) ? label : "'$label";
      output.write(
        '${row.day},"$safe",${v.entries},${money(v.cash)},${money(v.returned)},${money(v.manual)},${money(v.net)},${money(v.simulated)}\r\n',
      );
    }
    return utf8.encode(output.toString());
  }
}
