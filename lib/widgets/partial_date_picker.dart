import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../model/watch_entry.dart';

class PartialDatePicker extends StatefulWidget {
  const PartialDatePicker({
    super.key,
    required this.initialDate,
    required this.initialPrecision,
  });

  final DateTime? initialDate;
  final DatePrecision initialPrecision;

  @override
  State<PartialDatePicker> createState() => _PartialDatePickerState();
}

class _PartialDatePickerState extends State<PartialDatePicker> {
  late final TextEditingController year;
  late DatePrecision precision;
  late int month;
  late int day;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialDate ?? DateTime.now();
    year = TextEditingController(text: initial.year.toString());
    precision = widget.initialPrecision;
    month = initial.month;
    day = initial.day;
  }

  @override
  void dispose() {
    year.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final selectedYear = int.tryParse(year.text);
    final validYear =
        selectedYear != null && selectedYear >= 1900 && selectedYear <= 2100;
    final days = DateTime(validYear ? selectedYear : 2000, month + 1, 0).day;
    if (day > days) day = days;
    return AlertDialog(
      title: const Text('选择日期'),
      content: SizedBox(
        width: 320,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              children: [
                for (final value in DatePrecision.values)
                  ChoiceChip(
                    label: Text(switch (value) {
                      DatePrecision.year => '只到年',
                      DatePrecision.month => '到月份',
                      DatePrecision.day => '完整日期',
                    }),
                    selected: precision == value,
                    onSelected: (_) => setState(() => precision = value),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            TextField(
              controller: year,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(4),
              ],
              decoration: InputDecoration(
                labelText: '年份',
                errorText: year.text.isNotEmpty && !validYear
                    ? '请输入 1900–2100 年'
                    : null,
              ),
              onChanged: (_) => setState(() {}),
            ),
            if (precision != DatePrecision.year) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      initialValue: month,
                      decoration: const InputDecoration(labelText: '月份'),
                      items: [
                        for (var value = 1; value <= 12; value++)
                          DropdownMenuItem(
                            value: value,
                            child: Text('$value 月'),
                          ),
                      ],
                      onChanged: (value) => setState(() => month = value!),
                    ),
                  ),
                  if (precision == DatePrecision.day) ...[
                    const SizedBox(width: 12),
                    Expanded(
                      child: DropdownButtonFormField<int>(
                        key: ValueKey('$selectedYear-$month-$days'),
                        initialValue: day,
                        decoration: const InputDecoration(labelText: '日期'),
                        items: [
                          for (var value = 1; value <= days; value++)
                            DropdownMenuItem(
                              value: value,
                              child: Text('$value 日'),
                            ),
                        ],
                        onChanged: (value) => setState(() => day = value!),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: validYear
              ? () => Navigator.pop(context, (
                  date: DateTime(
                    selectedYear,
                    precision == DatePrecision.year ? 1 : month,
                    precision == DatePrecision.day ? day : 1,
                  ),
                  precision: precision,
                ))
              : null,
          child: const Text('确定'),
        ),
      ],
    );
  }
}
