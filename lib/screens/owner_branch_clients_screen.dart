import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:bloc_onboarding/utils/refresh_feedback.dart';

import '../features/profile/widgets/profile_subpage_app_bar.dart';
import '../features/salon/widgets/owner_branch_header_selector.dart';
import '../services/stylist_branch_selection.dart';
import '../utils/api_service.dart';
import '../utils/colors.dart';
import '../utils/localization_helper.dart';
import '../utils/price_formatter.dart';
import '../widgets/app_loader.dart';
import 'owner_branch_all_clients_screen.dart';
import 'package:fluttertoast/fluttertoast.dart';

class OwnerBranchClientsScreen extends StatefulWidget {
  const OwnerBranchClientsScreen({super.key});

  @override
  State<OwnerBranchClientsScreen> createState() =>
      OwnerBranchClientsScreenState();
}

class OwnerBranchClientsScreenState extends State<OwnerBranchClientsScreen> {
  static const double _nameColWidth = 220;
  static const double _visitsColWidth = 120;
  static const double _spendColWidth = 140;
  static const double _lastVisitColWidth = 160;
  static const double _statusColWidth = 120;
  static const double _actionColWidth = 120;
  static const double _tableHorizontalPadding = 16;

  final TextEditingController _searchController = TextEditingController();
  final ScrollController _tableHorizontalScrollController = ScrollController();
  final ScrollController _tableVerticalScrollController = ScrollController();
  final ApiService _apiService = ApiService();

  void _logClients(String event, {Object? details}) {
    debugPrint(
      '[OwnerClients] $event${details == null ? '' : ' | $details'}',
    );
  }

  List<_OwnerBranchOption> _branchOptions = const [];
  List<Map<String, dynamic>> _clients = const [];
  Map<String, dynamic>? _dashboardData;
  int? _selectedBranchId;
  String _selectedDateRange = 'this_month';
  String _activeCustomerTab = 'all_customers';
  int _currentPage = 1;
  bool _isLoadingBranches = true;
  bool _isLoadingClients = false;
  bool _isExporting = false;
  int _clientsLoadSerial = 0;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(() {
      _logClients(
        'search_changed',
        details:
            'query=${_searchController.text.trim()}, results=${_filteredClients.length}',
      );
    });
    _logClients('init');
    _loadData();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _tableHorizontalScrollController.dispose();
    _tableVerticalScrollController.dispose();
    super.dispose();
  }

  /// Called by the bottom bar each time the Clients tab is opened, so the list
  /// follows bookings and branch changes made in other tabs.
  Future<void> refreshFromCurrentSelection() async {
    if (_isLoadingBranches) return;
    _currentPage = 1;
    await _loadData();
  }

  Future<void> _loadData() async {
    _logClients('load_data_started');
    setState(() {
      _isLoadingBranches = true;
      _errorMessage = null;
    });

    try {
      final selection = await StylistBranchSelectionStore.load();
      final response = await _apiService.getSalonListApi();
      final data = (response['data'] as List?) ?? const [];
      final options = _extractBranchOptions(data);
      final selectedBranchId = options.any(
        (option) => option.branchId == selection.branchId,
      )
          ? selection.branchId
          : (options.isNotEmpty ? options.first.branchId : null);

      if (!mounted) return;
      setState(() {
        _branchOptions = options;
        _selectedBranchId = selectedBranchId;
        _isLoadingBranches = false;
      });
      _logClients(
        'load_data_success',
        details:
            'branches=${options.length}, selectedBranchId=$selectedBranchId',
      );

      if (selectedBranchId != null) {
        await _loadClientsForBranch(selectedBranchId, saveSelection: false);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isLoadingBranches = false;
        _errorMessage = error.toString();
      });
      _logClients('load_data_failed', details: error);
    }
  }

  List<_OwnerBranchOption> _extractBranchOptions(List<dynamic> rawSalons) {
    final options = <_OwnerBranchOption>[];
    for (final salonEntry in rawSalons) {
      if (salonEntry is! Map) continue;
      final salon = Map<String, dynamic>.from(salonEntry);
      final salonId = _asInt(salon['id']);
      if (salonId == null) continue;
      final salonName = (salon['name'] ?? '').toString().trim();
      final branches = (salon['branches'] as List?) ?? const [];
      for (final branchEntry in branches) {
        if (branchEntry is! Map) continue;
        final branch = Map<String, dynamic>.from(branchEntry);
        final branchId = _asInt(branch['id']);
        if (branchId == null) continue;
        options.add(
          _OwnerBranchOption(
            salonId: salonId,
            branchId: branchId,
            salonName: salonName,
            branchName: (branch['name'] ?? '').toString().trim(),
            address: _composeAddress(
              branch['address'] is Map
                  ? Map<String, dynamic>.from(branch['address'] as Map)
                  : null,
            ),
          ),
        );
      }
    }
    return options;
  }

  int? _asInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse('${value ?? ''}');
  }

  String _cleanText(dynamic value) {
    final text = value?.toString().trim() ?? '';
    if (text.isEmpty || text.toLowerCase() == 'null') {
      return '';
    }
    return text;
  }

  String _importClientsResultMessage(Map<String, dynamic> response) {
    final data = response['data'];
    if (data is Map) {
      final imported = _asInt(data['imported']);
      final skipped = _asInt(data['skipped']);
      if (imported != null || skipped != null) {
        return translateText(
          'Import completed: {imported} imported, {skipped} skipped.',
          params: {
            'imported': '${imported ?? 0}',
            'skipped': '${skipped ?? 0}',
          },
        );
      }
    }

    final message = _cleanText(response['message']);
    return message.isEmpty
        ? translateText('Clients imported successfully')
        : message;
  }

  String _composeAddress(Map<String, dynamic>? data) {
    if (data == null || data.isEmpty) return '';
    final segments = <String>[];

    void push(dynamic value) {
      final text = _cleanText(value);
      if (text.isNotEmpty && !segments.contains(text)) {
        segments.add(text);
      }
    }

    push(data['line1']);
    push(data['line2']);
    push(data['village']);
    push(data['district']);
    push(data['city']);
    push(data['state']);
    push(data['country']);
    push(data['postalCode']);
    return segments.join(', ');
  }

  List<Map<String, dynamic>> _extractClients(dynamic raw) {
    if (raw is Map) {
      final dashboard = Map<String, dynamic>.from(raw);
      final customerManagement = dashboard['customerManagement'];
      if (customerManagement is Map) {
        final table = customerManagement['table'];
        if (table is Map) {
          final rows = table['rows'];
          if (rows is List) {
            return rows
                .whereType<Map>()
                .map((item) => Map<String, dynamic>.from(item))
                .toList();
          }
        }
      }
    }

    if (raw is List) {
      return raw
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
    }
    if (raw is Map) {
      for (final key in const ['clients', 'items', 'results', 'data']) {
        final nested = raw[key];
        if (nested != null) {
          final extracted = _extractClients(nested);
          if (extracted.isNotEmpty) {
            return extracted;
          }
        }
      }
      return raw.isEmpty ? const [] : [Map<String, dynamic>.from(raw)];
    }
    return const [];
  }

  List<Map<String, dynamic>> _dashboardList(String key) {
    final value = _dashboardData?[key];
    if (value is List) {
      return value
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
    }
    return const [];
  }

  List<Map<String, dynamic>> get _summaryCards =>
      _dashboardList('summaryCards');

  List<Map<String, dynamic>> get _dateRanges {
    final filters = _dashboardData?['filters'];
    final ranges = filters is Map ? filters['availableDateRanges'] : null;
    if (ranges is List) {
      return ranges
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
    }
    return const [
      {'label': 'Today', 'value': 'today'},
      {'label': 'This Week', 'value': 'this_week'},
      {'label': 'This Month', 'value': 'this_month'},
      {'label': 'This Year', 'value': 'this_year'},
    ];
  }

  List<Map<String, dynamic>> get _customerTabs {
    final management = _dashboardData?['customerManagement'];
    final tabs = management is Map ? management['tabs'] : null;
    if (tabs is List) {
      return tabs
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
    }
    return const [
      {'label': 'All Customers', 'value': 'all_customers'},
      {'label': 'New Customers', 'value': 'new_customers'},
      {'label': 'Loyal Customers', 'value': 'loyal_customers'},
      {'label': 'Inactive Customers', 'value': 'inactive_customers'},
    ];
  }

  Map<String, dynamic> get _pagination {
    final management = _dashboardData?['customerManagement'];
    final table = management is Map ? management['table'] : null;
    final pagination = table is Map ? table['pagination'] : null;
    return pagination is Map
        ? Map<String, dynamic>.from(pagination)
        : const <String, dynamic>{};
  }

  Future<void> _loadClientsForBranch(
    int branchId, {
    bool saveSelection = true,
  }) async {
    _logClients(
      'load_clients_started',
      details: 'branchId=$branchId, saveSelection=$saveSelection',
    );
    // A slower, older request must not overwrite the branch loaded after it.
    final loadSerial = ++_clientsLoadSerial;
    setState(() {
      _isLoadingClients = true;
      _errorMessage = null;
    });

    try {
      final response = await _apiService.getBranchClients(
        branchId,
        selectedDateRange: _selectedDateRange,
        tab: _activeCustomerTab,
        page: _currentPage,
      );
      final dashboardData = response['data'] is Map
          ? Map<String, dynamic>.from(response['data'] as Map)
          : <String, dynamic>{};
      final clients = _extractClients(dashboardData);
      if (saveSelection) {
        final selected = _branchOptions.firstWhere(
          (option) => option.branchId == branchId,
        );
        await StylistBranchSelectionStore.save(
          salonId: selected.salonId,
          branchId: selected.branchId,
          salonName: selected.salonName,
          branchName: selected.branchName,
        );
      }

      if (!mounted || loadSerial != _clientsLoadSerial) return;
      setState(() {
        _selectedBranchId = branchId;
        _dashboardData = dashboardData;
        _clients = clients;
        _isLoadingClients = false;
      });
      _logClients(
        'load_clients_success',
        details: 'branchId=$branchId, clients=${clients.length}',
      );
    } catch (error) {
      if (!mounted || loadSerial != _clientsLoadSerial) return;
      setState(() {
        _isLoadingClients = false;
        _errorMessage = error.toString();
      });
      _logClients('load_clients_failed', details: error);
    }
  }

  // Customers are salon-scoped, so the client directory needs the salon that
  // owns the branch currently selected in the dashboard.
  int? get _selectedSalonId {
    final branchId = _selectedBranchId;
    if (branchId == null) return null;
    for (final option in _branchOptions) {
      if (option.branchId == branchId) return option.salonId;
    }
    return null;
  }

  Future<void> _reloadSelectedBranch({bool resetPage = true}) async {
    final branchId = _selectedBranchId;
    if (branchId == null) return;
    if (resetPage) _currentPage = 1;
    await _loadClientsForBranch(branchId, saveSelection: false);
  }

  List<Map<String, dynamic>> get _filteredClients {
    final query = _searchController.text.trim().toLowerCase();
    if (query.isEmpty) return _clients;
    return _clients.where((client) {
      final first = _cleanText(client['firstName']).toLowerCase();
      final last = _cleanText(client['lastName']).toLowerCase();
      final customerName = _clientName(client).toLowerCase();
      final email = _cleanText(client['email']).toLowerCase();
      final phone = _cleanText(
        client['phoneNumber'] ?? client['fullPhoneNumber'],
      ).toLowerCase();
      final fullName = '$first $last'.trim();
      return customerName.contains(query) ||
          fullName.contains(query) ||
          email.contains(query) ||
          phone.contains(query);
    }).toList();
  }

  String _clientName(Map<String, dynamic> client) {
    final customer = client['customer'];
    if (customer is Map) {
      final name = _cleanText(customer['name']);
      if (name.isNotEmpty) return name;
    }

    final name = [
      _cleanText(client['firstName']),
      _cleanText(client['lastName']),
    ].where((part) => part.isNotEmpty).join(' ');
    if (name.isNotEmpty) return name;
    return _cleanText(client['name']).isEmpty
        ? context.t('Customer')
        : _cleanText(client['name']);
  }

  String _clientEmail(Map<String, dynamic> client) {
    final customer = client['customer'];
    if (customer is Map) {
      final email = _cleanText(customer['email']);
      if (email.isNotEmpty) return email;
    }
    return _cleanText(client['email']);
  }

  String _clientPhone(Map<String, dynamic> client) {
    final customer = client['customer'];
    if (customer is Map) {
      for (final key in const [
        'fullPhoneNumber',
        'phoneNumber',
        'phone',
        'mobile',
      ]) {
        final phone = _cleanText(customer[key]);
        if (phone.isNotEmpty) return phone;
      }
    }
    for (final key in const [
      'fullPhoneNumber',
      'phoneNumber',
      'phone',
      'mobile',
    ]) {
      final phone = _cleanText(client[key]);
      if (phone.isNotEmpty) return phone;
    }
    return '';
  }

  String _clientInitials(Map<String, dynamic> client) {
    final customer = client['customer'];
    if (customer is Map) {
      final initials = _cleanText(customer['initials']);
      if (initials.isNotEmpty) return initials;
    }
    final words = _clientName(client)
        .split(RegExp(r'\s+'))
        .where((word) => word.trim().isNotEmpty)
        .toList();
    if (words.isEmpty) return 'C';
    return words.take(2).map((word) => word[0].toUpperCase()).join();
  }

  String _clientStatusLabel(Map<String, dynamic> client) {
    final status = client['status'];
    if (status is Map) {
      final label = _cleanText(status['label']);
      if (label.isNotEmpty) return label;
    }
    return client['active'] == false
        ? context.t('Inactive')
        : context.t('Active');
  }

  bool _isClientActive(Map<String, dynamic> client) {
    final status = client['status'];
    if (status is Map) {
      final value = _cleanText(status['value']).toLowerCase();
      if (value.isNotEmpty) return value != 'inactive';
    }
    return client['active'] != false;
  }

  String _clientTotalVisits(Map<String, dynamic> client) =>
      _cleanText(client['totalVisits']).isEmpty
          ? '0'
          : _cleanText(client['totalVisits']);

  String _clientTotalSpend(Map<String, dynamic> client) {
    final display = _cleanText(client['displayTotalSpend']);
    if (display.isNotEmpty) return display;
    return _formatAmount(client['totalSpend']);
  }

  String _clientLastVisit(Map<String, dynamic> client) {
    final display = _cleanText(client['displayLastVisit']);
    if (display.isNotEmpty) return display;
    return _formatDateValue(client['lastVisit']);
  }

  String _csvCell(String value) {
    final escaped = value.replaceAll('"', '""');
    return '"$escaped"';
  }

  String _csvFileSafeName(String value) {
    return value
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
  }

  String _formatDateValue(dynamic value) {
    final raw = _cleanText(value);
    if (raw.isEmpty) return 'N/A';
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return raw;
    return DateFormat('dd MMM yyyy').format(parsed.toLocal());
  }

  String _formatAmount(dynamic value) {
    final text = _cleanText(value);
    if (text.isEmpty) return 'N/A';
    final parsed = value is num ? value : num.tryParse(text);
    if (parsed == null) {
      return _cleanText(value).isEmpty ? 'N/A' : _cleanText(value);
    }
    return formatMinorAmount(parsed, trimZeroDecimals: true);
  }

  double _asDouble(dynamic value) {
    if (value is double) return value;
    if (value is num) return value.toDouble();
    return double.tryParse(_cleanText(value)) ?? 0;
  }

  String _formatMinorAmount(dynamic value, {String currency = 'INR'}) {
    final amount = value is num
        ? value.toDouble()
        : num.tryParse(_cleanText(value))?.toDouble();
    if (amount == null) return 'N/A';

    if (currency.toUpperCase() == 'INR') {
      return formatMinorAmount(amount);
    }
    final normalized = amount / 100;
    return '${currency.toUpperCase()} ${normalized.toStringAsFixed(2)}';
  }

  List<Map<String, dynamic>> _extractPurchases(dynamic raw) {
    if (raw is List) {
      return raw
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
    }
    if (raw is Map) {
      final map = Map<String, dynamic>.from(raw);
      if (map.containsKey('packages') || map.containsKey('deals')) {
        return [
          ..._extractPurchases(map['packages']),
          ..._extractPurchases(map['deals']),
        ];
      }
      for (final key in const [
        'purchases',
        'items',
        'results',
        'data',
        'orders',
        'carts',
      ]) {
        final nested = map[key];
        final extracted = _extractPurchases(nested);
        if (extracted.isNotEmpty) {
          return extracted;
        }
      }
      return map.isEmpty ? const [] : <Map<String, dynamic>>[map];
    }
    return const [];
  }

  String _purchaseDisplayName(Map<String, dynamic> purchase) {
    final candidates = [
      purchase['name'],
      purchase['packageName'],
      purchase['dealName'],
    ];
    for (final candidate in candidates) {
      final text = _cleanText(candidate);
      if (text.isNotEmpty) return text;
    }
    return _cleanText(purchase['purchaseType']).toUpperCase() == 'DEAL'
        ? translateText('Deal')
        : translateText('Package');
  }

  String _purchaseBranchName(Map<String, dynamic> purchase) {
    final branch = purchase['branch'];
    if (branch is Map) return _cleanText(branch['name']);
    return '';
  }

  Map<String, int> _purchaseTotals(Map<String, dynamic> purchase) {
    final totals = purchase['totals'];
    final map = totals is Map ? Map<String, dynamic>.from(totals) : const {};
    return {
      'included': _asInt(map['includedQty']) ?? 0,
      'used': _asInt(map['usedQty']) ?? 0,
      'pending': _asInt(map['pendingQty']) ?? 0,
    };
  }

  List<Map<String, dynamic>> _purchaseServices(Map<String, dynamic> purchase) {
    final services = purchase['services'];
    if (services is! List) return const [];
    return services
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
  }

  String _purchaseAmountLabel(Map<String, dynamic> purchase) {
    if (purchase.containsKey('paidAmountMinor')) {
      final value = purchase['paidAmountMinor'];
      final text = _cleanText(value);
      if (text.isNotEmpty) {
        return _formatMinorAmount(
          value,
          currency: _cleanText(purchase['currency']).isEmpty
              ? 'INR'
              : _cleanText(purchase['currency']),
        );
      }
    }
    final keys = [
      'totalAmount',
      'amount',
      'price',
      'netAmount',
      'grandTotal',
      'total',
      'paidAmount',
      'amountMinor',
      'totalMinor',
    ];
    for (final key in keys) {
      final value = purchase[key];
      final text = _cleanText(value);
      if (text.isNotEmpty) {
        return _formatAmount(value);
      }
    }
    return 'N/A';
  }

  Widget _buildClientHeaderCell(
    String label,
    double width, {
    Alignment alignment = Alignment.centerLeft,
  }) {
    return SizedBox(
      width: width,
      child: Align(
        alignment: alignment,
        child: Text(
          label,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: Color(0xFF6B7280),
          ),
        ),
      ),
    );
  }

  Widget _buildClientBodyCell(
    Widget child,
    double width, {
    Alignment alignment = Alignment.centerLeft,
  }) {
    return SizedBox(
      width: width,
      child: Align(alignment: alignment, child: child),
    );
  }

  Widget _customerDetailsPurchaseSection({
    required String title,
    required List<Map<String, dynamic>> purchases,
    required String emptyText,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              title,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.4,
                color: Color(0xFF6B7280),
              ),
            ),
            Text(
              '${purchases.length}',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: Color(0xFF6B7280),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (purchases.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFFCFAF8),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFE8DED6)),
            ),
            child: Text(
              emptyText,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13,
                color: Color(0xFF9CA3AF),
              ),
            ),
          )
        else
          Column(
            children: [
              for (final purchase in purchases) ...[
                _purchaseCard(purchase),
                if (purchase != purchases.last) const SizedBox(height: 10),
              ],
            ],
          ),
      ],
    );
  }

  Widget _purchaseCard(Map<String, dynamic> purchase) {
    final isDeal = _cleanText(purchase['purchaseType']).toUpperCase() == 'DEAL';
    final name = _purchaseDisplayName(purchase);
    final branchName = _purchaseBranchName(purchase);
    final status = _cleanText(purchase['status']);
    final isActive = status.toUpperCase() == 'ACTIVE';
    final paymentMethod = _cleanText(purchase['paymentMethod']);
    final purchasedAt = _formatDateValue(purchase['purchasedAt']);
    final timeLeftLabel = _cleanText(purchase['packageTimeLeftLabel']);
    final totals = _purchaseTotals(purchase);
    final included = totals['included'] ?? 0;
    final used = totals['used'] ?? 0;
    final pending = totals['pending'] ?? 0;
    final remaining = (included - used).clamp(0, included);
    final progress = included > 0 ? used / included : 0.0;
    final progressPercent = (progress * 100).round();
    final services = _purchaseServices(purchase);

    final metaParts = <String>[
      _purchaseAmountLabel(purchase),
      if (paymentMethod.isNotEmpty) paymentMethod,
      if (purchasedAt != 'N/A') 'Purchased $purchasedAt',
      if (timeLeftLabel.isNotEmpty) timeLeftLabel,
    ];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE8DED6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0xFFF4E8D1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  isDeal ? 'DL' : 'PKG',
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    color: Color(0xFF8B6500),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF111827),
                      ),
                    ),
                    if (branchName.isNotEmpty)
                      Text(
                        branchName,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF6B7280),
                        ),
                      ),
                  ],
                ),
              ),
              if (status.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: isActive
                        ? const Color(0xFFEFFAF3)
                        : const Color(0xFFFFEEF3),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    status,
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: isActive
                          ? const Color(0xFF15803D)
                          : const Color(0xFFE11D48),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            metaParts.join(' · '),
            style: const TextStyle(
              fontSize: 11,
              color: Color(0xFF6B7280),
            ),
          ),
          if (included > 0) ...[
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '$used/$included ${context.t('sessions used')}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF111827),
                  ),
                ),
                Text(
                  '$progressPercent%',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF111827),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: progress.clamp(0.0, 1.0),
                minHeight: 6,
                backgroundColor: const Color(0xFFF0E7DA),
                valueColor: const AlwaysStoppedAnimation<Color>(
                  Color(0xFF8B6500),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '$pending ${context.t('pending')} · $remaining ${context.t('remaining')}',
              style: const TextStyle(
                fontSize: 11,
                color: Color(0xFF6B7280),
              ),
            ),
          ],
          if (services.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              context.t('INCLUDED SERVICES'),
              style: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.4,
                color: Color(0xFF9CA3AF),
              ),
            ),
            const SizedBox(height: 6),
            for (final service in services)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        _cleanText(service['serviceName']),
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF111827),
                        ),
                      ),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.circle,
                          size: 6,
                          color: Color(0xFF15803D),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '${_asInt(service['remainingQty']) ?? 0} ${context.t('left of')} ${_asInt(service['includedQty']) ?? 0}',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF15803D),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }

  Future<void> _showCustomerDetailsDialog(Map<String, dynamic> client) async {
    final clientName = _clientName(client);
    final packages = _extractPurchases(client['packages']);
    final deals = _extractPurchases(client['deals']);

    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return Dialog(
          backgroundColor: Colors.white,
          insetPadding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480, maxHeight: 640),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
              child: RawScrollbar(
                thumbVisibility: true,
                trackVisibility: true,
                thickness: 4,
                radius: const Radius.circular(10),
                thumbColor: AppColors.starColor.withValues(alpha: 0.72),
                trackColor: const Color(0xFFFFF3D5),
                trackBorderColor: const Color(0xFFE8C774),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(right: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  translateText('CUSTOMER DETAILS'),
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.6,
                                    color: Color(0xFF9CA3AF),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  clientName.isEmpty ? 'Customer' : clientName,
                                  style: const TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF111827),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Visits: ${_clientTotalVisits(client)}',
                                  style: const TextStyle(
                                    fontSize: 13,
                                    color: Color(0xFF6B7280),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          OutlinedButton(
                            onPressed: () => Navigator.of(dialogContext).pop(),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppColors.starColor,
                              side: const BorderSide(
                                color: AppColors.starColor,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                            child: Text(context.t('Close')),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      const Divider(height: 1),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  translateText('STATUS'),
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.4,
                                    color: Color(0xFF9CA3AF),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  _clientStatusLabel(client),
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF111827),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  translateText('LAST VISIT'),
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.4,
                                    color: Color(0xFF9CA3AF),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  _clientLastVisit(client),
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF111827),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      _customerDetailsPurchaseSection(
                        title: 'PURCHASED PACKAGES',
                        purchases: packages,
                        emptyText: 'No purchased packages found.',
                      ),
                      const SizedBox(height: 18),
                      _customerDetailsPurchaseSection(
                        title: 'PURCHASED DEALS',
                        purchases: deals,
                        emptyText: 'No purchased deals found.',
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Future<String> _downloadsFilePath(String fileName) async {
    final downloadsDirectory = await getDownloadsDirectory();
    if (downloadsDirectory != null) {
      return '${downloadsDirectory.path}/$fileName';
    }

    final home = Platform.environment['HOME']?.trim();
    if (home != null && home.isNotEmpty) {
      return '$home/Downloads/$fileName';
    }

    final documentsDirectory = await getApplicationDocumentsDirectory();
    return '${documentsDirectory.path}/$fileName';
  }

  Future<void> _exportClients() async {
    final clientsToExport = _filteredClients;
    if (clientsToExport.isEmpty) {
      _showSnack(translateText('No clients found'));
      return;
    }
    if (_isExporting) return;
    _logClients(
      'export_clients_started',
      details:
          'branchId=$_selectedBranchId, count=${clientsToExport.length}, tab=$_activeCustomerTab',
    );

    setState(() => _isExporting = true);
    try {
      final rows = <String>[
        [
          'Customer',
          'Phone',
          'Email',
          'Total Visits',
          'Total Spend',
          'Last Visit',
          'Status',
        ].map(_csvCell).join(','),
      ];

      for (final client in clientsToExport) {
        rows.add(
          [
            _clientName(client),
            _clientPhone(client),
            _clientEmail(client),
            _clientTotalVisits(client),
            _clientTotalSpend(client),
            _clientLastVisit(client),
            _clientStatusLabel(client),
          ].map(_csvCell).join(','),
        );
      }

      final csv = rows.join('\n');
      final branchName = _branchOptions
          .cast<_OwnerBranchOption?>()
          .firstWhere(
            (option) => option?.branchId == _selectedBranchId,
            orElse: () => null,
          )
          ?.branchName
          .trim();
      final branchPart = _csvFileSafeName(
        branchName == null || branchName.isEmpty
            ? 'branch_clients'
            : branchName,
      );
      final tabPart = _csvFileSafeName(_activeCustomerTab);
      final datePart = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
      final fileName =
          '${branchPart.isEmpty ? 'branch_clients' : branchPart}_${tabPart.isEmpty ? 'all_customers' : tabPart}_$datePart.csv';

      final csvBytes = utf8.encode('\uFEFF$csv');
      final directory = await getTemporaryDirectory();
      final file = File('${directory.path}/$fileName');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(csvBytes, flush: true);

      final downloadsPath = await _downloadsFilePath(fileName);
      final downloadsFile = File(downloadsPath);
      await downloadsFile.parent.create(recursive: true);
      await downloadsFile.writeAsBytes(csvBytes, flush: true);
      _logClients(
        'export_clients_downloads_copy_created',
        details: downloadsFile.path,
      );

      if (!mounted) return;
      final renderBox = context.findRenderObject() as RenderBox?;
      final shareOrigin = renderBox == null
          ? null
          : renderBox.localToGlobal(Offset.zero) & renderBox.size;
      final result = await Share.shareXFiles(
        [
          XFile(
            file.path,
            mimeType: 'text/csv',
            name: fileName,
          ),
        ],
        subject: 'Clients Export',
        text:
            'Clients export: ${branchName?.isEmpty == false ? branchName : 'Branch clients'}',
        sharePositionOrigin: shareOrigin,
      );

      _logClients(
        'export_clients_success',
        details: 'shareFile=${file.path}, downloadsFile=${downloadsFile.path}',
      );
      if (result.status == ShareResultStatus.dismissed) {
        _showSnack(translateText('Export cancelled'));
      } else {
        _showSnack(translateText('Clients exported successfully'));
      }
    } catch (error) {
      _logClients('export_clients_failed', details: error);
      _showSnack(
        translateText(
          'Failed to export clients: {error}',
          params: {'error': error.toString()},
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isExporting = false);
      }
    }
  }

  Future<void> _showImportClientsModal() async {
    if (_selectedBranchId == null) {
      _showSnack(translateText('Please select a branch first.'));
      return;
    }
    _logClients(
      'open_import_clients_modal',
      details: 'branchId=$_selectedBranchId',
    );

    PlatformFile? selectedFile;
    bool isUploading = false;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            Future<void> pickFile() async {
              final result = await FilePicker.platform.pickFiles(
                type: FileType.custom,
                allowedExtensions: const ['xlsx', 'xls', 'csv'],
                withData: false,
              );
              if (result == null || result.files.isEmpty) return;
              _logClients(
                'import_file_picked',
                details: result.files.single.path ?? result.files.single.name,
              );
              setDialogState(() {
                selectedFile = result.files.single;
              });
            }

            Future<void> downloadTemplate() async {
              final template =
                  'phoneNumber,countryCode,firstName,lastName,email\n';
              final targetPath =
                  await _downloadsFilePath('branch_clients_template.csv');
              final file = File(targetPath);
              await file.parent.create(recursive: true);
              await file.writeAsString(template);
              if (!mounted) return;
              _showSnack(
                translateText(
                  'Template saved to {path}',
                  params: {'path': targetPath},
                ),
              );
            }

            Future<void> uploadFile() async {
              if (selectedFile?.path == null || selectedFile!.path!.isEmpty) {
                _showSnack(translateText('Please choose a file'));
                return;
              }
              setDialogState(() => isUploading = true);
              try {
                _logClients(
                  'import_upload_started',
                  details: selectedFile!.path,
                );
                final response = await _apiService.importClientsFile(
                  branchId: _selectedBranchId!,
                  file: File(selectedFile!.path!),
                );
                final resultMessage = _importClientsResultMessage(response);
                if (!mounted || !dialogContext.mounted) return;
                _logClients(
                  'import_upload_success',
                  details: 'branchId=$_selectedBranchId, response=$response',
                );
                Navigator.of(dialogContext).pop();
                setState(() {
                  _activeCustomerTab = 'all_customers';
                  _currentPage = 1;
                  _searchController.clear();
                });
                await _loadClientsForBranch(
                  _selectedBranchId!,
                  saveSelection: false,
                );
                if (!mounted) return;
                _showSnack(resultMessage);
              } catch (error) {
                _logClients('import_upload_failed', details: error);
                _showSnack(error.toString());
                if (dialogContext.mounted) {
                  setDialogState(() => isUploading = false);
                }
              }
            }

            return Dialog(
              insetPadding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              translateText('Import Branch Clients'),
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF111827),
                              ),
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.of(dialogContext).pop(),
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        context.t(
                          'Download the template, fill in the client details, and upload the completed file.',
                        ),
                        style: TextStyle(
                          fontSize: 14,
                          color: Color(0xFF6B7280),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        context.t('Supported formats: .xlsx, .xls, or .csv.'),
                        style: TextStyle(
                          fontSize: 14,
                          color: Color(0xFF6B7280),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: const Color(0xFFD1D5DB)),
                          color: const Color(0xFFFBFBFB),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              context.t('REQUIRED COLUMNS'),
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.6,
                                color: Color(0xFF374151),
                              ),
                            ),
                            SizedBox(height: 10),
                            Text(
                                '• phoneNumber (also accepts phone / mobile / mobileNumber)'),
                            SizedBox(height: 4),
                            Text('• countryCode'),
                            SizedBox(height: 4),
                            Text('• firstName'),
                            SizedBox(height: 4),
                            Text('• lastName'),
                            SizedBox(height: 4),
                            Text('• email'),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      OutlinedButton.icon(
                        onPressed: isUploading ? null : downloadTemplate,
                        icon: const Icon(Icons.file_download_outlined),
                        label: Text(context.t('Download Template')),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.starColor,
                          side: const BorderSide(color: AppColors.starColor),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      ),
                      const SizedBox(height: 18),
                      Text(
                        context.t('Upload completed file'),
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFD1D5DB)),
                        ),
                        child: Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 10,
                          runSpacing: 10,
                          children: [
                            OutlinedButton(
                              onPressed: isUploading ? null : pickFile,
                              style: OutlinedButton.styleFrom(
                                foregroundColor: AppColors.starColor,
                                side:
                                    const BorderSide(color: AppColors.starColor),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(999),
                                ),
                              ),
                              child: Text(context.t('Choose File')),
                            ),
                            Text(
                              selectedFile?.name ?? context.t('No file chosen'),
                              style: const TextStyle(color: Color(0xFF374151)),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 22),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          OutlinedButton(
                            onPressed: isUploading
                                ? null
                                : () => Navigator.of(dialogContext).pop(),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFF374151),
                              side: const BorderSide(
                                color: Color(0xFFD1D5DB),
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(999),
                              ),
                            ),
                            child: Text(translateText('Cancel')),
                          ),
                          const SizedBox(width: 10),
                          ElevatedButton(
                            onPressed: isUploading ? null : uploadFile,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.starColor,
                              foregroundColor: Colors.white,
                            ),
                            child: isUploading
                                ? AppLoader.inline(
                                    size: 18,
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  )
                                : Text(context.t('Upload & Import')),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildDateRangeDropdown() {
    return DropdownButtonHideUnderline(
      child: Container(
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFFE6D6C6)),
        ),
        child: DropdownButton<String>(
          value: _selectedDateRange,
          iconEnabledColor: AppColors.starColor,
          items: _dateRanges.map((range) {
            final label = _cleanText(range['label']);
            final value = _cleanText(range['value']);
            return DropdownMenuItem<String>(
              value: value.isEmpty ? 'this_month' : value,
              child: Text(context.t(label.isEmpty ? value : label)),
            );
          }).toList(),
          onChanged: _isLoadingClients
              ? null
              : (value) async {
                  if (value == null || value == _selectedDateRange) return;
                  setState(() => _selectedDateRange = value);
                  await _reloadSelectedBranch();
                },
        ),
      ),
    );
  }

  Widget _buildExportButton() {
    return SizedBox(
      height: 44,
      child: ElevatedButton(
        onPressed: _isExporting || _isLoadingClients ? null : _exportClients,
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.starColor,
          disabledBackgroundColor: const Color(0xFFB8A06D),
          foregroundColor: Colors.white,
          disabledForegroundColor: Colors.white,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
        child: _isExporting
            ? AppLoader.inline(
                size: 18,
                strokeWidth: 2,
                color: Colors.white,
              )
            : Text(
                context.t('Export'),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
      ),
    );
  }

  Widget _buildAllClientsButton() {
    final salonId = _selectedSalonId;
    return SizedBox(
      height: 44,
      child: OutlinedButton.icon(
        onPressed: salonId == null
            ? null
            : () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) =>
                        OwnerBranchAllClientsScreen(salonId: salonId),
                  ),
                );
              },
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.starColor,
          disabledForegroundColor: const Color(0xFFB8A06D),
          side: const BorderSide(color: AppColors.starColor),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
        icon: const Icon(Icons.people_alt_outlined, size: 18),
        label: Text(
          context.t('All Clients'),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
    );
  }

  Widget _buildSummaryCards() {
    final cards = _summaryCards;
    if (cards.isEmpty) return const SizedBox.shrink();

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 700;
        return GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: cards.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: isWide ? 4 : 2,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            mainAxisExtent: isWide ? 126 : 130,
          ),
          itemBuilder: (context, index) => _buildMetricCard(cards[index]),
        );
      },
    );
  }

  Widget _buildMetricCard(Map<String, dynamic> card) {
    final title = _cleanText(card['title']);
    final value = _cleanText(card['displayValue']).isEmpty
        ? _cleanText(card['value'])
        : _cleanText(card['displayValue']);
    final change = card['change'];
    final changeText = change is Map ? _cleanText(change['displayValue']) : '';
    final iconSource = _cleanText(card['icon']).isEmpty
        ? (title.isEmpty ? 'C' : title)
        : _cleanText(card['icon']);
    final iconText = iconSource.substring(0, 1).toUpperCase();

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE8D8C8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  context.t(title).toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    letterSpacing: 0.4,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF8A6F58),
                  ),
                ),
              ),
              Container(
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0xFFF4E8D1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  iconText,
                  style: const TextStyle(
                    color: Color(0xFF8B6500),
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ],
          ),
          const Spacer(),
          Text(
            value.isEmpty ? '0' : value,
            style: const TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w900,
              color: Colors.black,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: const LinearProgressIndicator(
                    value: 0,
                    minHeight: 4,
                    backgroundColor: Color(0xFFF1EBE4),
                    valueColor: AlwaysStoppedAnimation(Color(0xFF8B6500)),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                changeText.isEmpty ? '0%' : changeText,
                style: const TextStyle(
                  fontSize: 11,
                  color: Color(0xFF8A6F58),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildGrowthTrendCard() {
    final trend = _dashboardData?['customerGrowthTrend'];
    if (trend is! Map) return const SizedBox.shrink();
    final data = trend['data'] is List
        ? (trend['data'] as List)
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .toList()
        : <Map<String, dynamic>>[];

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE8D8C8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.t(
                        _cleanText(trend['title']).isEmpty
                            ? 'Customer Growth Trend'
                            : _cleanText(trend['title']),
                      ),
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      context.t(
                        _cleanText(trend['subtitle']).isEmpty
                            ? 'Daily customer acquisition and retention over the selected date range.'
                            : _cleanText(trend['subtitle']),
                      ),
                      style: const TextStyle(
                        fontSize: 13,
                        color: Color(0xFF6B5B4D),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              const _GrowthTrendLegend(),
            ],
          ),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, constraints) {
              final chartWidth =
                  constraints.maxWidth < 720 ? 720.0 : constraints.maxWidth;
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: chartWidth,
                  height: 260,
                  child: CustomPaint(
                    painter: _CustomerGrowthTrendPainter(
                      data: data,
                      asDouble: _asDouble,
                      cleanText: _cleanText,
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildCustomerManagementTitle() {
    final title = _cleanText(
      (_dashboardData?['customerManagement'] is Map
          ? (_dashboardData!['customerManagement'] as Map)['title']
          : null),
    );
    return Text(
      title.isEmpty ? context.t('Customer Management') : context.t(title),
      style: const TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w800,
      ),
    );
  }

  Widget _buildCustomerTabs() {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: _customerTabs.map((tab) {
          final value = _cleanText(tab['value']);
          final label = _cleanText(tab['label']);
          final isSelected = value == _activeCustomerTab;
          return Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              label: Text(context.t(label.isEmpty ? value : label)),
              selected: isSelected,
              selectedColor: AppColors.starColor,
              backgroundColor: const Color(0xFFF8F1E9),
              labelStyle: TextStyle(
                color: isSelected ? Colors.white : const Color(0xFF6B5B4D),
                fontWeight: FontWeight.w700,
              ),
              side: BorderSide.none,
              onSelected: _isLoadingClients
                  ? null
                  : (_) async {
                      if (value.isEmpty || value == _activeCustomerTab) return;
                      setState(() => _activeCustomerTab = value);
                      await _reloadSelectedBranch();
                    },
            ),
          );
        }).toList(),
      ),
    );
  }

  void _showSnack(String text) {
    if (!mounted) return;
    Fluttertoast.showToast(msg: text);
  }

  @override
  Widget build(BuildContext context) {
    final filteredClients = _filteredClients;

    return Scaffold(
      backgroundColor: const Color(0xFFFBF9F8),
      appBar: buildProfileSubpageAppBar(
        title: context.t('Clients'),
        automaticallyImplyLeading: false,
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: TextButton.icon(
              onPressed: _isLoadingClients ? null : _showImportClientsModal,
              style: TextButton.styleFrom(
                foregroundColor: AppColors.starColor,
                disabledForegroundColor: const Color(0xFFB8A06D),
                padding: const EdgeInsets.symmetric(horizontal: 10),
              ),
              icon: const Icon(Icons.upload_file_rounded, size: 18),
              label: Text(
                context.t('Import'),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
      body: Stack(
        children: [
          RefreshIndicator(
            color: AppColors.starColor,
            onRefresh: () => RefreshFeedback.playAndDetach(_loadData),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              physics: const AlwaysScrollableScrollPhysics(),
              children: [
                if (_isLoadingBranches || _branchOptions.length > 1) ...[
                  _ClientsBranchSelector(
                    isLoading: _isLoadingBranches,
                    branches: _branchOptions,
                    selectedBranchId: _selectedBranchId,
                    onBranchSelected: (branch) =>
                        _loadClientsForBranch(branch.branchId),
                  ),
                  const SizedBox(height: 18),
                ],
                LayoutBuilder(
                  builder: (context, constraints) {
                    final pageTitle = _cleanText(
                      _dashboardData?['page'] is Map
                          ? (_dashboardData!['page'] as Map)['title']
                          : null,
                    );

                    final title = Text(
                      pageTitle.isEmpty
                          ? context.t('Clients')
                          : context.t(pageTitle),
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    );

                    final isCompact = constraints.maxWidth < 520;

                    if (isCompact) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          title,
                          const SizedBox(height: 12),
                          SizedBox(
                            width: double.infinity,
                            child: Wrap(
                              alignment: WrapAlignment.end,
                              spacing: 10,
                              runSpacing: 10,
                              children: [
                                ConstrainedBox(
                                  constraints:
                                      const BoxConstraints(maxWidth: 220),
                                  child: _buildDateRangeDropdown(),
                                ),
                                _buildAllClientsButton(),
                                _buildExportButton(),
                              ],
                            ),
                          ),
                        ],
                      );
                    }

                    return Row(
                      children: [
                        Expanded(child: title),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 220),
                          child: _buildDateRangeDropdown(),
                        ),
                        const SizedBox(width: 10),
                        _buildAllClientsButton(),
                        const SizedBox(width: 10),
                        _buildExportButton(),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 12),
                _buildSummaryCards(),
                const SizedBox(height: 14),
                _buildGrowthTrendCard(),
                const SizedBox(height: 18),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final isCompact = constraints.maxWidth < 760;

                    final searchField = TextField(
                      controller: _searchController,
                      maxLength: 60,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        hintText: context.t("Search by user's name"),
                        prefixIcon: const Icon(Icons.search),
                        isDense: true,
                        filled: true,
                        fillColor: Colors.white,
                        counterText: '',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(999),
                          borderSide:
                              const BorderSide(color: Color(0xFFD1D5DB)),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(999),
                          borderSide:
                              const BorderSide(color: Color(0xFFD1D5DB)),
                        ),
                      ),
                    );

                    final exportButton = _buildExportButton();

                    if (isCompact) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildCustomerManagementTitle(),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(child: searchField),
                              const SizedBox(width: 10),
                              SizedBox(
                                width: 96,
                                child: exportButton,
                              ),
                            ],
                          ),
                        ],
                      );
                    }

                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(child: _buildCustomerManagementTitle()),
                        SizedBox(
                          width: 220,
                          child: searchField,
                        ),
                        const SizedBox(width: 10),
                        exportButton,
                      ],
                    );
                  },
                ),
                const SizedBox(height: 12),
                _buildCustomerTabs(),
                const SizedBox(height: 14),
                Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFE5E7EB)),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x12000000),
                        blurRadius: 10,
                        offset: Offset(0, 4),
                      ),
                    ],
                  ),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      if (_errorMessage != null && _clients.isEmpty) {
                        return Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text(_errorMessage!),
                        );
                      }
                      if (filteredClients.isEmpty) {
                        return Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text(context.t('No clients found')),
                        );
                      }

                      final baseFlexibleWidth = _nameColWidth +
                          _visitsColWidth +
                          _spendColWidth +
                          _lastVisitColWidth +
                          _statusColWidth +
                          _actionColWidth;
                      final minimumTableWidth =
                          baseFlexibleWidth + (_tableHorizontalPadding * 2);
                      final tableWidth =
                          constraints.maxWidth < minimumTableWidth
                              ? minimumTableWidth
                              : constraints.maxWidth;
                      final rowContentWidth =
                          tableWidth - (_tableHorizontalPadding * 2);
                      final extraWidth = rowContentWidth > baseFlexibleWidth
                          ? rowContentWidth - baseFlexibleWidth
                          : 0.0;
                      final nameColumnWidth =
                          _nameColWidth + (extraWidth * 0.5);
                      final visitsColumnWidth =
                          _visitsColWidth + (extraWidth * 0.1);
                      final spendColumnWidth =
                          _spendColWidth + (extraWidth * 0.1);
                      final lastVisitColumnWidth =
                          _lastVisitColWidth + (extraWidth * 0.15);
                      final statusColumnWidth =
                          _statusColWidth + (extraWidth * 0.08);
                      final actionColumnWidth =
                          _actionColWidth + (extraWidth * 0.07);

                      return RawScrollbar(
                        controller: _tableHorizontalScrollController,
                        thumbVisibility: true,
                        trackVisibility: true,
                        thickness: 4,
                        radius: const Radius.circular(10),
                        thumbColor: AppColors.starColor.withValues(alpha: 0.72),
                        trackColor: const Color(0xFFFFF3D5),
                        trackBorderColor: const Color(0xFFE8C774),
                        scrollbarOrientation: ScrollbarOrientation.bottom,
                        child: SingleChildScrollView(
                          controller: _tableHorizontalScrollController,
                          scrollDirection: Axis.horizontal,
                          child: SizedBox(
                            width: tableWidth,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: _tableHorizontalPadding,
                                    vertical: 12,
                                  ),
                                  decoration: const BoxDecoration(
                                    color: Color(0xFFF3F4F6),
                                    borderRadius: BorderRadius.vertical(
                                      top: Radius.circular(14),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      _buildClientHeaderCell(
                                        'CUSTOMER',
                                        nameColumnWidth,
                                      ),
                                      _buildClientHeaderCell(
                                        'TOTAL VISITS',
                                        visitsColumnWidth,
                                      ),
                                      _buildClientHeaderCell(
                                        'TOTAL SPEND',
                                        spendColumnWidth,
                                      ),
                                      _buildClientHeaderCell(
                                        'LAST VISIT',
                                        lastVisitColumnWidth,
                                      ),
                                      _buildClientHeaderCell(
                                        'STATUS',
                                        statusColumnWidth,
                                      ),
                                      _buildClientHeaderCell(
                                        'ACTION',
                                        actionColumnWidth,
                                        alignment: Alignment.centerRight,
                                      ),
                                    ],
                                  ),
                                ),
                                RawScrollbar(
                                  controller: _tableVerticalScrollController,
                                  thumbVisibility: true,
                                  trackVisibility: true,
                                  thickness: 4,
                                  radius: const Radius.circular(10),
                                  thumbColor: AppColors.starColor
                                      .withValues(alpha: 0.72),
                                  trackColor: const Color(0xFFFFF3D5),
                                  trackBorderColor: const Color(0xFFE8C774),
                                  child: ConstrainedBox(
                                    constraints:
                                        const BoxConstraints(maxHeight: 480),
                                    child: SingleChildScrollView(
                                      controller:
                                          _tableVerticalScrollController,
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          ...filteredClients
                                              .asMap()
                                              .entries
                                              .map((entry) {
                                            final client = entry.value;
                                            final name = _clientName(client);
                                            final isActive =
                                                _isClientActive(client);
                                            return Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal:
                                                    _tableHorizontalPadding,
                                                vertical: 14,
                                              ),
                                              decoration: const BoxDecoration(
                                                border: Border(
                                                  top: BorderSide(
                                                      color: Color(0xFFF1F5F9)),
                                                ),
                                              ),
                                              child: Row(
                                                children: [
                                                  _buildClientBodyCell(
                                                    Row(
                                                      children: [
                                                        CircleAvatar(
                                                          radius: 18,
                                                          backgroundColor:
                                                              const Color(
                                                                  0xFFF4E8D1),
                                                          child: Text(
                                                            _clientInitials(
                                                                client),
                                                            style:
                                                                const TextStyle(
                                                              color: Color(
                                                                  0xFF8B6500),
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w900,
                                                              fontSize: 12,
                                                            ),
                                                          ),
                                                        ),
                                                        const SizedBox(
                                                            width: 10),
                                                        Expanded(
                                                          child: Text(
                                                            name,
                                                            maxLines: 1,
                                                            overflow:
                                                                TextOverflow
                                                                    .ellipsis,
                                                            style:
                                                                const TextStyle(
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w700,
                                                            ),
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                    nameColumnWidth,
                                                  ),
                                                  _buildClientBodyCell(
                                                    Text(_clientTotalVisits(
                                                        client)),
                                                    visitsColumnWidth,
                                                  ),
                                                  _buildClientBodyCell(
                                                    Text(_clientTotalSpend(
                                                        client)),
                                                    spendColumnWidth,
                                                  ),
                                                  _buildClientBodyCell(
                                                    Text(_clientLastVisit(
                                                        client)),
                                                    lastVisitColumnWidth,
                                                  ),
                                                  _buildClientBodyCell(
                                                    Container(
                                                      padding: const EdgeInsets
                                                          .symmetric(
                                                        horizontal: 10,
                                                        vertical: 5,
                                                      ),
                                                      decoration: BoxDecoration(
                                                        color: isActive
                                                            ? const Color(
                                                                0xFFEFFAF3)
                                                            : const Color(
                                                                0xFFFFEEF3),
                                                        borderRadius:
                                                            BorderRadius
                                                                .circular(999),
                                                      ),
                                                      child: Text(
                                                        _clientStatusLabel(
                                                            client),
                                                        style: TextStyle(
                                                          color: isActive
                                                              ? const Color(
                                                                  0xFF15803D)
                                                              : const Color(
                                                                  0xFFE11D48),
                                                          fontWeight:
                                                              FontWeight.w700,
                                                          fontSize: 12,
                                                        ),
                                                      ),
                                                    ),
                                                    statusColumnWidth,
                                                  ),
                                                  _buildClientBodyCell(
                                                    OutlinedButton(
                                                      onPressed: () =>
                                                          _showCustomerDetailsDialog(
                                                              client),
                                                      style: OutlinedButton
                                                          .styleFrom(
                                                        foregroundColor:
                                                            AppColors.starColor,
                                                        side: const BorderSide(
                                                          color: AppColors
                                                              .starColor,
                                                        ),
                                                        padding:
                                                            const EdgeInsets
                                                                .symmetric(
                                                          horizontal: 14,
                                                          vertical: 10,
                                                        ),
                                                        shape:
                                                            RoundedRectangleBorder(
                                                          borderRadius:
                                                              BorderRadius
                                                                  .circular(10),
                                                        ),
                                                      ),
                                                      child: Text(
                                                        translateText('View'),
                                                        style: TextStyle(
                                                          fontWeight:
                                                              FontWeight.w700,
                                                        ),
                                                      ),
                                                    ),
                                                    actionColumnWidth,
                                                    alignment:
                                                        Alignment.centerRight,
                                                  ),
                                                ],
                                              ),
                                            );
                                          }),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'Showing ${_cleanText(_pagination['from']).isEmpty ? 0 : _pagination['from']} to ${_cleanText(_pagination['to']).isEmpty ? filteredClients.length : _pagination['to']} of ${_cleanText(_pagination['totalRecords']).isEmpty ? filteredClients.length : _pagination['totalRecords']} results',
                  style: const TextStyle(
                    fontSize: 14,
                    color: Color(0xFF6B7280),
                  ),
                ),
              ],
            ),
          ),
          if (_isLoadingBranches || _isLoadingClients)
            Positioned.fill(
              child: AbsorbPointer(
                child: Container(
                  color: Colors.black.withValues(alpha: 0.08),
                  child: AppLoader.page(),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _GrowthTrendLegend extends StatelessWidget {
  const _GrowthTrendLegend();

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: const [
        _GrowthLegendItem(label: 'New', color: Color(0xFF7A5A10)),
        SizedBox(width: 14),
        _GrowthLegendItem(label: 'Returning', color: Color(0xFFB48A45)),
      ],
    );
  }
}

class _GrowthLegendItem extends StatelessWidget {
  const _GrowthLegendItem({
    required this.label,
    required this.color,
  });

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          context.t(label),
          style: const TextStyle(fontSize: 11, color: Color(0xFF8A6F58)),
        ),
      ],
    );
  }
}

class _CustomerGrowthTrendPainter extends CustomPainter {
  const _CustomerGrowthTrendPainter({
    required this.data,
    required this.asDouble,
    required this.cleanText,
  });

  final List<Map<String, dynamic>> data;
  final double Function(dynamic value) asDouble;
  final String Function(dynamic value) cleanText;

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = const Color(0xFFF1E4D7)
      ..strokeWidth = 1;
    final newPaint = Paint()
      ..color = const Color(0xFF7A5A10)
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    final returningPaint = Paint()
      ..color = const Color(0xFFB48A45)
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    final textPainter = TextPainter(textDirection: ui.TextDirection.ltr);

    const leftPadding = 34.0;
    const topPadding = 12.0;
    const rightPadding = 10.0;
    const bottomPadding = 28.0;
    final chartWidth = size.width - leftPadding - rightPadding;
    final chartHeight = size.height - topPadding - bottomPadding;
    final pointsData = data.isEmpty ? <Map<String, dynamic>>[const {}] : data;
    final maxObserved = pointsData.fold<double>(0, (maxValue, item) {
      return math.max(
        maxValue,
        math.max(_newValue(item), _returningValue(item)),
      );
    });
    final maxValue = math.max(4, maxObserved.ceil()).toDouble();

    for (var index = 0; index <= 4; index++) {
      final value = maxValue * index / 4;
      final y = topPadding + chartHeight - chartHeight * index / 4;
      _drawDashedLine(
        canvas,
        Offset(leftPadding, y),
        Offset(size.width - rightPadding, y),
        gridPaint,
      );
      textPainter.text = TextSpan(
        text: value.round().toString(),
        style: const TextStyle(fontSize: 10, color: Color(0xFF8A6F58)),
      );
      textPainter.layout();
      textPainter.paint(
        canvas,
        Offset(leftPadding - textPainter.width - 8, y - 6),
      );
    }

    _drawDashedLine(
      canvas,
      Offset(leftPadding + chartWidth / 2, topPadding),
      Offset(leftPadding + chartWidth / 2, topPadding + chartHeight),
      gridPaint,
    );

    final newPoints = <Offset>[];
    final returningPoints = <Offset>[];
    final slotCount = pointsData.length <= 1 ? 1 : pointsData.length - 1;

    for (var index = 0; index < pointsData.length; index++) {
      final item = pointsData[index];
      final x = pointsData.length <= 1
          ? leftPadding + chartWidth / 2
          : leftPadding + chartWidth * index / slotCount;
      newPoints.add(Offset(x, _valueY(_newValue(item), maxValue, chartHeight)));
      returningPoints.add(
        Offset(x, _valueY(_returningValue(item), maxValue, chartHeight)),
      );

      final label = _pointLabel(item, index);
      if (label.isNotEmpty) {
        textPainter.text = TextSpan(
          text: label,
          style: const TextStyle(fontSize: 10, color: Color(0xFF8A6F58)),
        );
        textPainter.layout(maxWidth: 80);
        textPainter.paint(
          canvas,
          Offset(
            x - textPainter.width / 2,
            topPadding + chartHeight + 9,
          ),
        );
      }
    }

    _drawPath(canvas, newPoints, newPaint);
    _drawPath(canvas, returningPoints, returningPaint);

    final newDotPaint = Paint()..color = const Color(0xFF7A5A10);
    final returningDotPaint = Paint()..color = const Color(0xFFB48A45);
    for (final point in newPoints) {
      canvas.drawCircle(point, 3, newDotPaint);
    }
    for (final point in returningPoints) {
      canvas.drawCircle(point, 3, returningDotPaint);
    }
  }

  double _valueY(double value, double maxValue, double chartHeight) {
    const topPadding = 12.0;
    return topPadding + chartHeight - (value / maxValue) * chartHeight;
  }

  double _newValue(Map<String, dynamic> item) {
    for (final key in const [
      'new',
      'newCustomers',
      'new_customers',
      'newCustomerCount',
      'new_count',
    ]) {
      final value = asDouble(item[key]);
      if (value != 0) return value;
    }
    return 0;
  }

  double _returningValue(Map<String, dynamic> item) {
    for (final key in const [
      'returning',
      'returningCustomers',
      'returning_customers',
      'returningCustomerCount',
      'returning_count',
    ]) {
      final value = asDouble(item[key]);
      if (value != 0) return value;
    }
    return 0;
  }

  String _pointLabel(Map<String, dynamic> item, int index) {
    for (final key in const ['label', 'displayDate', 'dateLabel', 'date']) {
      final text = cleanText(item[key]);
      if (text.isEmpty) continue;
      final parsed = DateTime.tryParse(text);
      if (parsed != null) return DateFormat('d MMM').format(parsed.toLocal());
      return text;
    }
    return index == 0 ? '1 Jun' : '';
  }

  void _drawPath(Canvas canvas, List<Offset> points, Paint paint) {
    if (points.length < 2) return;
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (final point in points.skip(1)) {
      path.lineTo(point.dx, point.dy);
    }
    canvas.drawPath(path, paint);
  }

  void _drawDashedLine(Canvas canvas, Offset start, Offset end, Paint paint) {
    const dashWidth = 4.0;
    const dashSpace = 4.0;
    final isVertical = (start.dx - end.dx).abs() < 0.01;
    var current = isVertical ? start.dy : start.dx;
    final endValue = isVertical ? end.dy : end.dx;
    while (current < endValue) {
      final next = math.min(current + dashWidth, endValue);
      canvas.drawLine(
        isVertical ? Offset(start.dx, current) : Offset(current, start.dy),
        isVertical ? Offset(end.dx, next) : Offset(next, end.dy),
        paint,
      );
      current += dashWidth + dashSpace;
    }
  }

  @override
  bool shouldRepaint(covariant _CustomerGrowthTrendPainter oldDelegate) {
    return oldDelegate.data != data;
  }
}

class _OwnerBranchOption {
  const _OwnerBranchOption({
    required this.salonId,
    required this.branchId,
    required this.salonName,
    required this.branchName,
    required this.address,
  });

  final int salonId;
  final int branchId;
  final String salonName;
  final String branchName;
  final String address;

  String get displayLabel => branchName.isEmpty ? salonName : branchName;
}

class _ClientsBranchSelector extends StatelessWidget {
  const _ClientsBranchSelector({
    required this.isLoading,
    required this.branches,
    required this.selectedBranchId,
    required this.onBranchSelected,
  });

  final bool isLoading;
  final List<_OwnerBranchOption> branches;
  final int? selectedBranchId;
  final ValueChanged<_OwnerBranchOption> onBranchSelected;

  @override
  Widget build(BuildContext context) {
    _OwnerBranchOption? selected;
    for (final branch in branches) {
      if (branch.branchId == selectedBranchId) {
        selected = branch;
        break;
      }
    }

    // Only show the loading spinner in place of the selector when there are
    // no branch options yet. A pull-to-refresh flips isLoading back to true
    // too, but once branches have loaded once, keep showing the selected
    // branch instead of tearing it down mid-refresh.
    if (isLoading && branches.isEmpty) {
      return _SharedBranchSelectorShell(
        child: Align(
          alignment: Alignment.centerLeft,
          child: AppLoader.inline(
            strokeWidth: 2,
            color: Color(0xFF8B6500),
          ),
        ),
      );
    }

    if (branches.isEmpty) {
      return _SharedBranchSelectorShell(
        child: Text(
          context.t('No branches available'),
          style: const TextStyle(
            color: Color(0xFF78716C),
            fontWeight: FontWeight.w600,
          ),
        ),
      );
    }

    final selectedBranch = selected ?? branches.first;
    return OwnerBranchHeaderSelector<int>(
      label: selectedBranch.displayLabel,
      options: branches
          .map(
            (branch) => OwnerBranchHeaderSelectorOption<int>(
              value: branch.branchId,
              label: branch.displayLabel,
              subtitle: branch.address,
            ),
          )
          .toList(),
      selectedValue: selectedBranch.branchId,
      placeholder: context.t('Select Branch'),
      isInteractive: branches.length > 1,
      onSelected: (branchId) {
        final branch = branches.firstWhere(
          (item) => item.branchId == branchId,
          orElse: () => selectedBranch,
        );
        onBranchSelected(branch);
      },
    );
  }
}

class _SharedBranchSelectorShell extends StatelessWidget {
  const _SharedBranchSelectorShell({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: 82),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFD9CBBB)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x08000000),
            blurRadius: 14,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: child,
    );
  }
}
