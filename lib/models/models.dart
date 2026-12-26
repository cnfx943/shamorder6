import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

enum UserRole { customer, courier, storeOwner, storeEmployee, accountant, admin }

enum PaymentMethod { shamCash, cashOnDelivery }

enum PaymentStatus {
  pendingVerification,
  verified,
  rejected,
  cashPending,
  cashCollected,
}

enum OrderStatus {
  pendingPayment,
  pendingStore,
  preparing,
  readyForPickup,
  onTheWay,
  delivered,
  rejected,
  cancelled,
}

extension OrderStatusX on OrderStatus {
  String get labelAr {
    switch (this) {
      case OrderStatus.pendingPayment:
        return 'بانتظار تأكيد الدفع (شام كاش)';
      case OrderStatus.pendingStore:
        return 'بانتظار موافقة المتجر';
      case OrderStatus.preparing:
        return 'قيد التحضير';
      case OrderStatus.readyForPickup:
        return 'جاهز لاستلام المندوب';
      case OrderStatus.onTheWay:
        return 'المندوب في الطريق إليك';
      case OrderStatus.delivered:
        return 'تم التوصيل بنجاح';
      case OrderStatus.rejected:
        return 'تم رفض الطلب';
      case OrderStatus.cancelled:
        return 'تم إلغاء الطلب';
    }
  }

  bool get isTerminal =>
      this == OrderStatus.delivered ||
      this == OrderStatus.rejected ||
      this == OrderStatus.cancelled;

  bool get canCustomerCancel =>
      this == OrderStatus.pendingPayment || this == OrderStatus.pendingStore;

  /// التحقق من قانونية انتقال حالة الطلب (State Machine)
  bool canTransitionTo(OrderStatus next) {
    switch (this) {
      case OrderStatus.pendingPayment:
        return next == OrderStatus.pendingStore ||
            next == OrderStatus.rejected ||
            next == OrderStatus.cancelled;
      case OrderStatus.pendingStore:
        return next == OrderStatus.preparing ||
            next == OrderStatus.rejected ||
            next == OrderStatus.cancelled;
      case OrderStatus.preparing:
        return next == OrderStatus.readyForPickup ||
            next == OrderStatus.cancelled;
      case OrderStatus.readyForPickup:
        return next == OrderStatus.onTheWay || next == OrderStatus.cancelled;
      case OrderStatus.onTheWay:
        return next == OrderStatus.delivered;
      case OrderStatus.delivered:
      case OrderStatus.rejected:
      case OrderStatus.cancelled:
        return false;
    }
  }
}

enum LedgerEntryType {
  topup,
  codCollected,
  cashSettlement,
  commission,
  storeCredit,
  storeSettlement,
  adjustment,
}

class DeliveryZone {
  final String id;
  final String name;
  final LatLng center;
  final double radiusMeters;
  final Color color;

  const DeliveryZone({
    required this.id,
    required this.name,
    required this.center,
    required this.radiusMeters,
    required this.color,
  });

  factory DeliveryZone.fromJson(Map<String, dynamic> json) {
    return DeliveryZone(
      id: json['id'] as String,
      name: json['name_ar'] as String,
      center: LatLng(
        (json['lat'] as num).toDouble(),
        (json['lng'] as num).toDouble(),
      ),
      radiusMeters: (json['radius_meters'] as num).toDouble(),
      color: Color(
        int.parse((json['color_hex'] as String).replaceFirst('#', '0xFF')),
      ),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name_ar': name,
        'lat': center.latitude,
        'lng': center.longitude,
        'radius_meters': radiusMeters,
      };
}

class MenuItem {
  final String id;
  final String name;
  final String description;
  final int priceSyp;
  final bool isAvailable;
  final String? imageUrl;

  const MenuItem({
    required this.id,
    required this.name,
    required this.description,
    required this.priceSyp,
    this.isAvailable = true,
    this.imageUrl,
  });

  MenuItem copyWith({
    String? name,
    String? description,
    int? priceSyp,
    bool? isAvailable,
    String? imageUrl,
  }) =>
      MenuItem(
        id: id,
        name: name ?? this.name,
        description: description ?? this.description,
        priceSyp: priceSyp ?? this.priceSyp,
        isAvailable: isAvailable ?? this.isAvailable,
        imageUrl: imageUrl ?? this.imageUrl,
      );

  factory MenuItem.fromJson(Map<String, dynamic> json) => MenuItem(
        id: json['id'] as String,
        name: json['name'] as String,
        description: (json['description'] as String?) ?? '',
        priceSyp: (json['price_syp'] as num).round(),
        isAvailable: (json['is_available'] as bool?) ?? true,
        imageUrl: json['image_url'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'description': description,
        'price_syp': priceSyp,
        'is_available': isAvailable,
        'image_url': imageUrl,
      };
}

class Restaurant {
  final String id;
  final String name;
  final String type; // 'مطعم' | 'سوبر ماركت'
  final String category;
  final String zoneId;
  final LatLng location;
  final double rating;
  final int prepMinutes;
  final String badge;
  final bool isOpen;
  final double commissionRate;
  int payableBalanceSyp;
  final String? imageUrl;
  final List<MenuItem> menu;

  Restaurant({
    required this.id,
    required this.name,
    required this.type,
    required this.category,
    required this.zoneId,
    required this.location,
    required this.rating,
    required this.prepMinutes,
    required this.badge,
    this.isOpen = true,
    this.commissionRate = 0.10,
    this.payableBalanceSyp = 0,
    this.imageUrl,
    required List<MenuItem> menu,
  }) : menu = List.of(menu);

  factory Restaurant.fromJson(Map<String, dynamic> json) => Restaurant(
        id: json['id'] as String,
        name: json['name'] as String,
        type: (json['type'] == 'supermarket' || json['type'] == 'سوبر ماركت')
            ? 'سوبر ماركت'
            : 'مطعم',
        category: json['category'] as String,
        zoneId: json['zone_id'] as String,
        location: LatLng(
          (json['lat'] as num).toDouble(),
          (json['lng'] as num).toDouble(),
        ),
        rating: (json['rating'] as num).toDouble(),
        prepMinutes: (json['prep_minutes'] as num).round(),
        badge: (json['badge'] as String?) ?? '',
        isOpen: (json['is_open'] as bool?) ?? true,
        commissionRate: (json['commission_rate'] as num?)?.toDouble() ?? 0.10,
        payableBalanceSyp:
            (json['payable_balance_syp'] as num?)?.round() ?? 0,
        imageUrl: json['image_url'] as String?,
        menu: ((json['menu_items'] as List?) ?? const [])
            .map((e) => MenuItem.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'type': type == 'سوبر ماركت' ? 'supermarket' : 'restaurant',
        'category': category,
        'zone_id': zoneId,
        'lat': location.latitude,
        'lng': location.longitude,
        'rating': rating,
        'prep_minutes': prepMinutes,
        'badge': badge,
        'is_open': isOpen,
        'commission_rate': commissionRate,
        'payable_balance_syp': payableBalanceSyp,
        'image_url': imageUrl,
        'menu_items': menu.map((e) => e.toJson()).toList(),
      };
}

class CartItem {
  final Restaurant restaurant;
  final MenuItem item;
  int quantity;

  CartItem({
    required this.restaurant,
    required this.item,
    this.quantity = 1,
  });

  int get lineTotal => item.priceSyp * quantity;
}

class OrderLineItem {
  final String menuItemId;
  final String nameSnapshot;
  final int unitPriceSnapshot;
  final int quantity;

  const OrderLineItem({
    required this.menuItemId,
    required this.nameSnapshot,
    required this.unitPriceSnapshot,
    required this.quantity,
  });

  Map<String, dynamic> toJson() => {
        'menu_item_id': menuItemId,
        'name_snapshot': nameSnapshot,
        'unit_price_snapshot': unitPriceSnapshot,
        'quantity': quantity,
      };
}

class DeliveryMetrics {
  final double distanceKm;
  final int feeSyp;
  final int etaMin;
  final int etaMax;
  final int etaMid;

  const DeliveryMetrics({
    required this.distanceKm,
    required this.feeSyp,
    required this.etaMin,
    required this.etaMax,
    required this.etaMid,
  });
}

class EmployeeAccount {
  final String id;
  final String name;
  final String phone;
  final String role;
  int balanceSyp;
  int cashDueSyp;
  bool allowTopUp;
  bool isOnline;

  EmployeeAccount({
    required this.id,
    required this.name,
    required this.phone,
    required this.role,
    this.balanceSyp = 0,
    this.cashDueSyp = 0,
    this.allowTopUp = false,
    this.isOnline = true,
  });
}

class WalletLedgerEntry {
  final String id;
  final String? accountId;
  final String? storeId;
  final LedgerEntryType type;
  final int amountSyp;
  final String? orderId;
  final String? receiptRef;
  final String? idempotencyKey;
  final String note;
  final String createdBy;
  final DateTime createdAt;

  const WalletLedgerEntry({
    required this.id,
    this.accountId,
    this.storeId,
    required this.type,
    required this.amountSyp,
    this.orderId,
    this.receiptRef,
    this.idempotencyKey,
    this.note = '',
    required this.createdBy,
    required this.createdAt,
  });
}

class AuditLogEntry {
  final String id;
  final String actor;
  final String action;
  final String targetId;
  final String details;
  final DateTime createdAt;

  const AuditLogEntry({
    required this.id,
    required this.actor,
    required this.action,
    required this.targetId,
    required this.details,
    required this.createdAt,
  });
}

class ActiveOrder {
  final String id;
  final String clientRequestId;
  final String customerName;
  final String customerPhone;
  final Restaurant restaurant;
  final LatLng customerLocation;
  final String customerLabel;
  final List<OrderLineItem> items;
  final String itemsSummary;
  final String customerNote;
  final int subtotal;
  final int deliveryFee;
  final int total;
  int commissionSyp;
  int storeNetSyp;
  final double distanceKm;
  final PaymentMethod paymentMethod;
  PaymentStatus paymentStatus;
  final String paymentRef;
  String? rejectionReason;
  int remainingSeconds;
  OrderStatus status;
  String? claimedById;
  String? claimedByName;
  final DateTime createdAt;
  DateTime updatedAt;

  ActiveOrder({
    required this.id,
    required this.clientRequestId,
    required this.customerName,
    required this.customerPhone,
    required this.restaurant,
    required this.customerLocation,
    required this.customerLabel,
    this.items = const [],
    required this.itemsSummary,
    this.customerNote = '',
    required this.subtotal,
    required this.deliveryFee,
    required this.total,
    this.commissionSyp = 0,
    this.storeNetSyp = 0,
    required this.distanceKm,
    required this.paymentMethod,
    required this.paymentStatus,
    required this.paymentRef,
    this.rejectionReason,
    required this.remainingSeconds,
    required this.status,
    this.claimedById,
    this.claimedByName,
    DateTime? createdAt,
    DateTime? updatedAt,
  })  : createdAt = createdAt ?? DateTime.now(),
        updatedAt = updatedAt ?? DateTime.now();

  /// للتوافق مع أي كود يقرأ مرحلة رقمية (0..3)
  int get stageIndex {
    switch (status) {
      case OrderStatus.pendingPayment:
      case OrderStatus.pendingStore:
        return 0;
      case OrderStatus.preparing:
      case OrderStatus.readyForPickup:
        return 1;
      case OrderStatus.onTheWay:
        return 2;
      case OrderStatus.delivered:
      case OrderStatus.rejected:
      case OrderStatus.cancelled:
        return 3;
    }
  }
}
