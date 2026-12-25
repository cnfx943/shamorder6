import 'dart:async';
import 'dart:io';
import 'package:supabase_flutter/supabase_flutter.dart';

/// ترجمة أخطاء الخادم والشبكة والمصادقة إلى رسائل عربية واضحة للمستخدم (v3.7).
class ErrorMapper {
  static String toArabicMessage(Object error) {
    if (error is SocketException) {
      return 'لا يوجد اتصال بالإنترنت. يرجى التحقق من الشبكة والمحاولة مجدداً.';
    }
    if (error is TimeoutException) {
      return 'انتهت مهلة الاتصال بالخادم. لم يتم تأكيد العملية.';
    }
    if (error is AuthException) {
      final msg = error.message.toLowerCase();
      if (msg.contains('invalid login') || msg.contains('invalid credentials')) {
        return 'بيانات الدخول غير صحيحة.';
      }
      if (msg.contains('otp') || (msg.contains('token') && msg.contains('expired'))) {
        return 'رمز التحقق غير صحيح أو منتهي الصلاحية.';
      }
      if (msg.contains('jwt') || msg.contains('session') || msg.contains('refresh')) {
        return 'انتهت صلاحية الجلسة. يرجى تسجيل الدخول من جديد.';
      }
      if (msg.contains('rate limit') || msg.contains('too many')) {
        return 'محاولات كثيرة جداً. يرجى الانتظار قليلاً ثم المحاولة.';
      }
      return 'تعذر إتمام المصادقة: ${error.message}';
    }
    if (error is PostgrestException) {
      final msg = error.message.toLowerCase();
      if (error.code == '42501' || msg.contains('forbidden') || msg.contains('permission denied')) {
        return 'ليست لديك صلاحية لتنفيذ هذه العملية.';
      }
      if (msg.contains('rate limit')) {
        return 'تم تجاوز الحد المسموح من الطلبات. يرجى الانتظار قليلاً.';
      }
      if (error.code == '23505' && msg.contains('sham_cash')) {
        return 'رقم حوالة شام كاش مستخدم مسبقاً ولا يمكن تكراره.';
      }
      if (error.code == '23505' && msg.contains('receipt_ref')) {
        return 'رقم إيصال التسوية مستخدم مسبقاً ولا يمكن تكراره.';
      }
      if (error.code == '23505') {
        return 'تم تسجيل هذه العملية مسبقاً (منع التكرار).';
      }
      if (msg.contains('cash limit exceeded')) {
        return 'تجاوزت سقف العهدة النقدية المسموح. يرجى تسوية العهدة أولاً.';
      }
      if (msg.contains('active order limit')) {
        return 'وصلت للحد الأقصى من الطلبات النشطة.';
      }
      if (msg.contains('must be online')) {
        return 'يجب تفعيل حالة التوفر (متصل) لاستلام الطلبات.';
      }
      if (msg.contains('invalid order status transition')) {
        return 'انتقال حالة الطلب غير مسموح به.';
      }
      if (msg.contains('insufficient')) {
        return 'الرصيد غير كافٍ لإتمام العملية.';
      }
      if (msg.contains('duplicate menu_item_id')) {
        return 'يوجد صنف مكرر في الطلب. يرجى تحديث السلة والمحاولة.';
      }
      if (msg.contains('not available') || msg.contains('must be in')) {
        return 'لا يمكن تنفيذ الإجراء في حالة الطلب الحالية.';
      }
      if (msg.contains('outside damascus') || msg.contains('outside supported syria')) {
        return 'موقع التوصيل خارج مناطق تغطية دمشق وريفها.';
      }
      return 'رفض الخادم العملية: ${error.message}';
    }
    return error.toString().replaceFirst('Exception: ', '');
  }
}
