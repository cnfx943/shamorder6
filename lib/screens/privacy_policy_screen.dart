import 'package:flutter/material.dart';

/// صفحة سياسة الخصوصية وشروط الاستخدام داخل التطبيق (shamorder).
class PrivacyPolicyScreen extends StatelessWidget {
  const PrivacyPolicyScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('سياسة الخصوصية وشروط الاستخدام'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: const [
          _PolicySection(
            title: '1. من نحن',
            body:
                'تطبيق shamorder (شام أوردر) هو خدمة توصيل طلبات الطعام والسوبر ماركت في دمشق وريفها. نلتزم بحماية خصوصية بيانات المستخدمين والموظفين واستخدامها فقط لتنفيذ الطلبات وتحسين الخدمة.',
          ),
          _PolicySection(
            title: '2. البيانات التي نجمعها',
            body:
                '• الاسم ورقم الهاتف السوري لإنشاء الحساب والتواصل بخصوص الطلبات.\n'
                '• الموقع الجغرافي (GPS) عند الطلب لتحديد عنوان التوصيل وحساب الأجرة، وللمندوبين أثناء الدوام لتتبع مسار التوصيل.\n'
                '• تفاصيل الطلب والملاحظات ومرجع التحويل عند الدفع عبر شام كاش.\n'
                '• صورة الهوية للموظفين والمندوبين لأغراض التوثيق والأمان الداخلي فقط.',
          ),
          _PolicySection(
            title: '3. كيف نستخدم بياناتك',
            body:
                'تُستخدم البيانات حصرياً لمعالجة الطلبات، وتوصيلها عبر المندوب، والتواصل عند الحاجة، ومنع إساءة الاستخدام. لا نقوم ببيع أو مشاركة بياناتك الشخصية مع جهات إعلانية أو أطراف ثالثة خارج نطاق تنفيذ الطلب.',
          ),
          _PolicySection(
            title: '4. مشاركة البيانات مع المندوب',
            body:
                'عند إرسال طلبية، تظهر للمندوب والإدارة المعلومات الضرورية للتوصيل فقط: اسم الزبون، رقم الهاتف، العنوان/الموقع، تفاصيل الأصناف المطلوبة، والملاحظات.',
          ),
          _PolicySection(
            title: '5. حماية البيانات والتخزين',
            body:
                'يتم تخزين البيانات عبر بنية سحابية مؤمّنة (Supabase) مع تشفير الاتصال (HTTPS) وتقييد صلاحيات الوصول حسب الدور (زبون، مندوب، متجر، محاسب، مدير).',
          ),
          _PolicySection(
            title: '6. حذف الحساب والتواصل',
            body:
                'يمكنك طلب تعديل بياناتك أو حذف حسابك في أي وقت عبر رقم التواصل والشكاوى الظاهر في صفحة «الحساب والإدارة». تُحفظ فقط السجلات المالية الأساسية عند وجود معاملات مكتملة وفق متطلبات المحاسبة.',
          ),
          _PolicySection(
            title: '7. شروط الاستخدام الأساسية',
            body:
                '• يرجى إدخال رقم هاتف وعنوان توصيل صحيحين لضمان وصول الطلب.\n'
                '• الأسعار وأجرة التوصيل تُعرض بوضوح قبل تأكيد الطلب.\n'
                '• نحتفظ بحق تحديث هذه السياسة عند إضافة مزايا أو مناطق جديدة.',
          ),
          SizedBox(height: 12),
          Text(
            'آخر تحديث: 2026',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: Colors.black54),
          ),
          SizedBox(height: 20),
        ],
      ),
    );
  }
}

class _PolicySection extends StatelessWidget {
  final String title;
  final String body;
  const _PolicySection({required this.title, required this.body});

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 14.5,
                color: Color(0xFF1E1B18),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              body,
              style: const TextStyle(
                fontSize: 13,
                height: 1.55,
                color: Color(0xFF3E352F),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
