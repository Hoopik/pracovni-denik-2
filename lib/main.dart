import 'package:pdf/widgets.dart' as pw;
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

import 'dart:convert';
import 'dart:math' as math;
import 'package:file_picker/file_picker.dart';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

final themePreference = ValueNotifier<ThemeMode>(ThemeMode.system);
ThemeMode readTheme(SharedPreferences p) => ThemeMode.values.firstWhere((v)=>v.name==p.getString('denik2_theme'),orElse:()=>ThemeMode.system);
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();

  themePreference.value=readTheme(prefs);
  runApp(ValueListenableBuilder<ThemeMode>(valueListenable:themePreference,builder:(context,mode,_)=>MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'Pracovní deník 2.0',
    theme: ThemeData(
      useMaterial3: true,
      colorSchemeSeed: Colors.blue,
      brightness: Brightness.light,
    ),
    darkTheme: ThemeData(
      useMaterial3: true,
      colorSchemeSeed: Colors.blue,
      brightness: Brightness.dark,
    ),
    themeMode: mode,
    home: Diary(prefs: prefs),
  )));
}

class Diary extends StatefulWidget {
  final SharedPreferences prefs;

  const Diary({super.key, required this.prefs});

  @override
  State<Diary> createState() => _DiaryState();
}

class _DiaryState extends State<Diary> {
  DateTime month = DateTime(
    DateTime.now().year,
    DateTime.now().month,
  );

  Map<String, dynamic> records = {};
  bool autoHours = true;
  bool get jointTime => widget.prefs.getBool('denik2_jointTime') ?? true;
  bool get exactMinutes => widget.prefs.getBool('denik2_exactMinutes') ?? false;
  bool get offerNow => widget.prefs.getBool('denik2_offerNow') ?? true;
  bool get showTravel => widget.prefs.getBool('denik2_showTravel') ?? true;
  bool get showBonus => widget.prefs.getBool('denik2_showBonus') ?? true;
  bool get showEarnings => widget.prefs.getBool('denik2_showEarnings') ?? true;
  double get defaultRate => parse(widget.prefs.getString('denik2_defaultRate') ?? '200') ?? 200;
  double get travelPercent => parse(widget.prefs.getString('denik2_travelPercent') ?? '50') ?? 50;
  Future<void> preference(String key,bool value) async {
    await widget.prefs.setBool('denik2_$key',value);
    if (mounted) setState(() {});
  }
  Future<void> freezeMonthRate() async {
    if (widget.prefs.containsKey(financeKey)) return;
    await widget.prefs.setString(financeKey,jsonEncode({'rate':formatHours(defaultRate),'travelRate':formatHours(defaultRate*travelPercent/100),'travelPercent':formatHours(travelPercent),'note':''}));
  }

  double sumField(String field) {
    double sum = 0;
    for (int d = 1; d <= days; d++) {
      sum += parse((entry(d)[field] ?? '').toString()) ?? 0;
    }
    return sum;
  }
  String get financeKey => 'denik2_finance_${month.year}_${month.month}';
  Map<String, dynamic> get finance {
    final defaults = <String,dynamic>{'rate':formatHours(defaultRate),'travelRate':formatHours(defaultRate*travelPercent/100),'note':''};
    try { return {...defaults,...Map<String,dynamic>.from(jsonDecode(widget.prefs.getString(financeKey) ?? '{}'))}; }
    catch (_) { return defaults; }
  }
  double get monthRate=>parse((finance['rate']??'').toString())??defaultRate;
  double get monthTravelPercent=>parse((finance['travelPercent']??'').toString())??(monthRate>0?(parse((finance['travelRate']??'').toString())??0)*100/monthRate:travelPercent);
  double travelWithinShift(int d) {
    final e=entry(d);
    final hours=parse((e['h']??'').toString())??0;
    final travel=parse((e['travel']??'').toString())??0;
    return travel>hours?hours:travel;
  }
  double get paidTravel {
    double sum=0;
    for(int d=1;d<=days;d++){sum+=travelWithinShift(d);}
    return sum;
  }
  double get actualWork => sumField('h')-paidTravel;
  bool get invalidTravel {
    for(int d=1;d<=days;d++){
      final e=entry(d);
      final raw=(e['travel']??'').toString();
      if(raw.isNotEmpty && (parse(raw)==null || (parse(raw)??0)> (parse((e['h']??'').toString())??0)))return true;
    }
    return false;
  }
  double get earnings => actualWork * (parse((finance['rate'] ?? '').toString()) ?? 0) + paidTravel * (parse((finance['travelRate'] ?? '').toString()) ?? 0) + sumField('bonus');
  Future<Map<String, String>?> editFields(String title, Map<String, String> values, Map<String, String> labels, Set<String> numeric) async {
    final controllers = {for (final k in values.keys) k: TextEditingController(text: values[k])};
    final result = await showDialog<Map<String, String>>(context: context, builder: (ctx) => AlertDialog(
      title: Text(title),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        for (final k in values.keys) TextField(controller: controllers[k], keyboardType: numeric.contains(k) ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text, decoration: InputDecoration(labelText: labels[k])),
      ])),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Zrušit')), FilledButton(onPressed: () {
        if (numeric.any((k) => controllers[k]!.text.isNotEmpty && parse(controllers[k]!.text) == null)) return;
        Navigator.pop(ctx, {for (final k in values.keys) k: controllers[k]!.text});
      }, child: const Text('Uložit'))],
    ));
    await Future<void>.delayed(const Duration(milliseconds: 350));
    for (final c in controllers.values) { c.dispose(); }
    return result;
  }
  String backupJson() {
    final data = <String, dynamic>{};
    for (final k in widget.prefs.getKeys()) {
      if (k.startsWith('denik2_')) data[k] = widget.prefs.get(k);
    }
    return jsonEncode({'format':'denik2-v1','data':data});
  }
  Future<void> backupFile() async {
    try {
      final date=DateTime.now().toIso8601String().substring(0,10);
      await FilePicker.platform.saveFile(dialogTitle:'Uložit zálohu',fileName:'pracovni-denik-$date.json',type:FileType.custom,allowedExtensions:['json'],bytes:Uint8List.fromList(utf8.encode(backupJson())));
    } catch (_) {if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Soubor se nepodařilo uložit. Použij kopírování zálohy.')));}
  }
  Future<void> restoreFile() async {
    try{
      final picked=await FilePicker.platform.pickFiles(type:FileType.custom,allowedExtensions:['json'],withData:true);
      if(picked==null||!mounted)return;
      final bytes=picked.files.single.bytes;
      if(bytes==null)throw FormatException();
      await restore(backupText:utf8.decode(bytes));
    }catch(_){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Soubor zálohy nelze načíst.')));}
  }
  Future<void> backup() async {
    await Clipboard.setData(ClipboardData(text:backupJson()));
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Záloha zkopírována. Ulož ji bezpečně mimo aplikaci.')));
  }
  Future<void> restore({String? backupText}) async {
    final result = backupText!=null?{'backup':backupText}:await editFields('Obnovit zálohu – přepíše odpovídající záznamy', {'backup':''}, {'backup':'Vlož text zálohy'}, {});
    if (result == null || !mounted) return;
    try {
      final decoded = jsonDecode(result['backup']!);
      if (decoded is! Map || decoded['format'] != 'denik2-v1' || decoded['data'] is! Map) throw FormatException();
      final data = Map<String, dynamic>.from(decoded['data']);
      for (final e in data.entries) {
        if (const {'denik2_autoHours','denik2_jointTime','denik2_exactMinutes','denik2_offerNow','denik2_showTravel','denik2_showBonus','denik2_showEarnings'}.contains(e.key) ? e.value is! bool : e.value is! String) throw FormatException();
        if (e.key == 'denik2_diary') {
          final map = jsonDecode(e.value as String);
          if (map is! Map || map.values.any((v) => v is! Map)) throw FormatException();
        }
        if (e.key == 'denik2_invoices') {
          final list = jsonDecode(e.value as String);
          if (list is! List || list.any((v) => v is! Map)) throw FormatException();
        }
      }
      for (final e in data.entries) {
        if (!e.key.startsWith('denik2_') || (e.value is! String && e.value is! bool)) throw FormatException();
        if (e.key == 'denik2_diary' || e.key.startsWith('denik2_finance_')) {
          if (e.value is! String || jsonDecode(e.value) is! Map) throw FormatException();
        }
      }
      final confirm = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(title: const Text('Opravdu obnovit zálohu?'), content: const Text('Odpovídající údaje budou přepsány.'), actions: [TextButton(onPressed: () => Navigator.pop(ctx,false), child: const Text('Zrušit')), FilledButton(onPressed: () => Navigator.pop(ctx,true), child: const Text('Obnovit'))]));
      if (confirm != true || !mounted) return;
      for (final e in data.entries) {
        if (e.value is bool) { await widget.prefs.setBool(e.key,e.value as bool); }
        else { await widget.prefs.setString(e.key,e.value as String); }
      }
      if (!mounted) return;
      themePreference.value=readTheme(widget.prefs);
      setState(() {
        records = Map<String,dynamic>.from(jsonDecode(widget.prefs.getString('denik2_diary') ?? '{}'));
        autoHours = widget.prefs.getBool('denik2_autoHours') ?? true;
      });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Záloha obnovena.')));
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Neplatná záloha nebo chyba při obnově.')));
    }
  }
  List<Map<String,dynamic>> get invoiceHistory {
    try {
      return (jsonDecode(widget.prefs.getString('denik2_invoices') ?? '[]') as List).map((e) => Map<String,dynamic>.from(e as Map)).toList();
    } catch (_) { return []; }
  }
  String nextInvoiceNumber() {
    final year=DateTime.now().year;
    int max=0;
    for(final item in invoiceHistory){
      final p=item['number'].toString().split('/');
      if(p.length==2 && p[1]=='$year'){final n=int.tryParse(p[0])??0;if(n>max)max=n;}
    }
    return '${max+1}/$year';
  }
  static const partyFields=['Name','Street','City','Zip','Country','Ico','Dic','Email','Phone'];
  static const bankFields=['account','iban','swift','bank','issuer'];
  Map<String,String> invoiceDefaults({Map<String,dynamic>? template}){
    final result=<String,String>{};
    for(final prefix in ['supplier','customer']){
      for(final suffix in partyFields){
        final key='$prefix$suffix';
        result[key]=(template?[key]??widget.prefs.getString('denik2_$key')??'').toString();
      }
      if(result['${prefix}Name']!.isEmpty){
        result['${prefix}Name']=(template?[prefix]??widget.prefs.getString('denik2_$prefix')??'').toString();
      }
    }
    for(final key in bankFields){result[key]=(template?[key]??widget.prefs.getString('denik2_$key')??'').toString();}
    return result;
  }
  String partyText(Map<String,String> data,String p){
    String v(String key)=>data['$p$key']?.trim()??'';
    return [v('Name'),v('Street'),[v('Zip'),v('City')].where((x)=>x.isNotEmpty).join(' '),v('Country'),if(v('Ico').isNotEmpty)'IČO: ${v('Ico')}',if(v('Dic').isNotEmpty)'DIČ: ${v('Dic')}',v('Email')].where((x)=>x.isNotEmpty).join('\n');
  }
  Future<void> saveInvoiceDefaults(Map<String,String> result) async {
    for(final p in ['supplier','customer']){
      for(final suffix in partyFields){final key='$p$suffix';await widget.prefs.setString('denik2_$key',result[key]??'');}
      await widget.prefs.setString('denik2_$p',partyText(result,p));
    }
    for(final key in bankFields){await widget.prefs.setString('denik2_$key',result[key]??'');}
  }
  Future<void> invoiceSettings() async {
    final result=await showDialog<Map<String,String>>(context:context,builder:(_)=>InvoiceEditor(initial:invoiceDefaults(),settingsOnly:true,prefs:widget.prefs));
    if(result!=null)await saveInvoiceDefaults(result);
  }
  String? accountToIban(String raw){
    final account=raw.replaceAll(RegExp(r'\s+'),'');
    final m=RegExp(r'^(?:(\d{1,6})-)?(\d{1,10})/(\d{4})$').firstMatch(account);
    if(m==null)return null;
    final bban=m.group(3)!+(m.group(1)??'').padLeft(6,'0')+m.group(2)!.padLeft(10,'0');
    int rem=0;
    for(final c in (bban+'123500').split('')){rem=(rem*10+int.parse(c))%97;}
    return 'CZ${(98-rem).toString().padLeft(2,'0')}$bban';
  }
  Future<void> showInvoices() async {
    final history = invoiceHistory.reversed.toList();
    await showDialog<void>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Historie faktur'),
      content: SizedBox(width: 440, height: 320, child: history.isEmpty ? const Text('Zatím žádné faktury.') : ListView(shrinkWrap:true, children: [
        for (final item in history) ListTile(
          title: Text('Faktura ${item['number']} – ${item['amount']} Kč'),
          subtitle: Text('${item['customer']}\nVystaveno: ${item['issued']} • Splatnost: ${item['due']}'),
          onTap: () async { try { await Printing.sharePdf(bytes:await invoicePdf(item),filename:'faktura.pdf'); } catch (_) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('PDF nelze otevřít.'))); } },
          trailing: PopupMenuButton<String>(tooltip:'Možnosti faktury',onSelected:(v){Navigator.pop(ctx);invoice(template:item,editing:v=='edit');},itemBuilder:(_)=>const [PopupMenuItem(value:'edit',child:Text('Upravit / nahradit')),PopupMenuItem(value:'copy',child:Text('Použít jako šablonu'))]),
        )
      ])),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Zavřít'))],
    ));
  }
  Future<void> invoice({Map<String,dynamic>? template,bool editing=false}) async {
    if(invalidTravel&&!editing){
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Před vystavením faktury oprav cestovní hodiny přesahující délku směny.')));
      return;
    }
    final now=DateTime.now();
    final number=editing?(template?['number']??nextInvoiceNumber()).toString():nextInvoiceNumber();
    final initial=<String,String>{...invoiceDefaults(template:template),'number':number,'vs':number.replaceAll(RegExp(r'[^0-9]'),''),'issued':now.toIso8601String().substring(0,10),'due':now.add(const Duration(days:14)).toIso8601String().substring(0,10),'description':'Práce a cestovné – ${month.month}/${month.year}','amount':earnings.toStringAsFixed(2),'period':'01.${two(month.month)}.${month.year} – ${two(days)}.${two(month.month)}.${month.year}'};
    if(editing&&template!=null){initial['period']='';for(final key in ['number','vs','issued','due','description','amount','period']){if(template[key]!=null)initial[key]=template[key].toString();}}
    Map<String,String>? draft;
    while(mounted){
      draft=await showDialog<Map<String,String>>(context:context,builder:(_)=>InvoiceEditor(initial:initial,prefs:widget.prefs));
      if(draft==null||!mounted)return;
      initial.addAll(draft);
      final entered=draft['number']!.trim();
      final matches=invoiceHistory.where((e)=>e['number'].toString()==entered).toList();
      if(matches.isEmpty)break;
      final old=matches.first;
      final newAmount=draft['amount'];
      final confirm=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
        title:Text('Nahradit fakturu $entered?'),
        content:Text('Faktura s tímto číslem již existuje.\n\nPůvodní částka: ${old['amount']} Kč\nNová částka: $newAmount Kč\n\nPo potvrzení bude nahrazena v historii. Již stažené nebo odeslané PDF se nezmění.'),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Nenahrazovat')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Nahradit'))],
      ));
      if(!mounted)return;
      if(confirm==true)break;
    }
    final result=draft;
    if(result==null||!mounted)return;
    final amount=parse(result['amount']!);
    var iban=result['iban']!.replaceAll(RegExp(r'\s+'),'').toUpperCase();
    final account=result['account']!.trim();
    final swift=result['swift']!.replaceAll(RegExp(r'\s+'),'').toUpperCase();
    final vs=result['vs']!.trim();
    final derived=account.isEmpty?null:accountToIban(account);
    if(iban.isEmpty&&derived!=null)iban=derived;
    bool dateOk(String key){final v=result[key]!;final parsed=DateTime.tryParse(v);return parsed!=null&&parsed.toIso8601String().substring(0,10)==v;}
    final invalid=amount==null||amount<=0||result['supplierName']!.trim().isEmpty||result['customerName']!.trim().isEmpty||result['number']!.trim().isEmpty||!dateOk('issued')||!dateOk('due')||(dateOk('issued')&&dateOk('due')&&result['due']!.compareTo(result['issued']!)<0)||(iban.isNotEmpty&&!validIban(iban))||(account.isNotEmpty&&(derived==null||derived!=iban))||(swift.isNotEmpty&&!RegExp(r'^[A-Z]{6}[A-Z0-9]{2}([A-Z0-9]{3})?$').hasMatch(swift))||(vs.isNotEmpty&&!RegExp(r'^\d{1,10}$').hasMatch(vs));
    if(invalid){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Zkontroluj údaje, částku, data, účet, IBAN, SWIFT a variabilní symbol. Účet a IBAN musí souhlasit.')));return;}
    result['iban']=iban;result['swift']=swift;result['vs']=vs;
    result['supplier']=partyText(result,'supplier');result['customer']=partyText(result,'customer');
    result['number'] = result['number']!.trim();
    final item = <String,dynamic>{...result,'iban':iban,'amount':amount!.toStringAsFixed(2)};
    try {
      final bytes = await invoicePdf(item);
      final history=invoiceHistory;
      final index=history.indexWhere((e)=>e['number'].toString()==item['number']);
      if(index<0){history.add(item);}else{history[index]=item;}
      if(!await widget.prefs.setString('denik2_invoices',jsonEncode(history)))throw StateError('Invoice save failed');
      await saveInvoiceDefaults(result);
      await Printing.sharePdf(bytes:bytes,filename:'faktura-${item['number'].toString().replaceAll(RegExp(r'[^a-zA-Z0-9_-]'),'_')}.pdf');
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Chyba při vytváření nebo sdílení PDF. Zkontroluj historii faktur.')));
    }
  }
  bool validIban(String iban) {
    if (!RegExp(r'^CZ[0-9]{22}$').hasMatch(iban)) return false;
    final digits = iban.substring(4) + '1235' + iban.substring(2,4);
    int remainder = 0;
    for (final c in digits.split('')) { remainder = (remainder * 10 + int.parse(c)) % 97; }
    return remainder == 1;
  }
  Future<Uint8List> invoicePdf(Map<String,dynamic> item) async {
    final font = pw.Font.ttf(await rootBundle.load('assets/fonts/NotoSans-Regular.ttf'));
    final bold = pw.Font.ttf(await rootBundle.load('assets/fonts/NotoSans-Bold.ttf'));
    final doc = pw.Document();
    const graphite=PdfColor.fromInt(0xff303944);
    const pale=PdfColor.fromInt(0xffedf0f3);
    const border=PdfColor.fromInt(0xffb8bfc7);
    String v(String key)=>(item[key]??'').toString().trim();
    String date(String key){final d=DateTime.tryParse(v(key));return d==null?v(key):'${two(d.day)}.${two(d.month)}.${d.year}';}
    String money(String value){final parts=(parse(value)??0).toStringAsFixed(2).split('.');final whole=parts[0].replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'),(_)=>' ');return '$whole,${parts[1]} Kč';}
    final amount=money(v('amount'));
    final iban=v('iban').replaceAll(RegExp(r'\s+'),'');
    final displayIban=iban.replaceAllMapped(RegExp(r'.{1,4}'),(m)=>'${m[0]} ').trim();
    final vs=(item['vs']??v('number').replaceAll(RegExp(r'[^0-9]'),'')).toString();
    final qr='SPD*1.0*ACC:$iban*AM:${(parse(v('amount'))??0).toStringAsFixed(2)}*CC:CZK${RegExp(r'^\d{1,10}$').hasMatch(vs)?'*X-VS:$vs':''}';
    pw.Widget t(String value,{double size=10,bool strong=false,PdfColor? color})=>pw.Text(value,style:pw.TextStyle(fontSize:size,fontWeight:strong?pw.FontWeight.bold:pw.FontWeight.normal,color:color??graphite));
    pw.Widget line(String label,String value,{bool strong=false})=>pw.Padding(padding:const pw.EdgeInsets.symmetric(vertical:3),child:pw.Row(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[pw.Expanded(child:t(label,size:9)),pw.Expanded(child:pw.Align(alignment:pw.Alignment.centerRight,child:t(value,strong:strong)))]));
    pw.Widget panel(String heading,List<pw.Widget> contents)=>pw.Container(decoration:pw.BoxDecoration(border:pw.Border.all(color:border,width:0.7),borderRadius:pw.BorderRadius.circular(4)),child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.stretch,children:[
      pw.Container(color:pale,padding:const pw.EdgeInsets.symmetric(horizontal:12,vertical:8),child:t(heading,size:11,strong:true)),
      pw.Padding(padding:const pw.EdgeInsets.all(12),child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:contents)),
    ]));
    List<pw.Widget> party(String p){
      if(v('${p}Name').isEmpty)return [t(v(p))];
      return [t(v('${p}Name'),size:13,strong:true),pw.SizedBox(height:5),
        for(final x in [v('${p}Street'),[v('${p}Zip'),v('${p}City')].where((x)=>x.isNotEmpty).join(' '),v('${p}Country')])if(x.isNotEmpty)t(x),
        pw.SizedBox(height:7),if(v('${p}Ico').isNotEmpty)t('IČO: ${v('${p}Ico')}'),if(v('${p}Dic').isNotEmpty)t('DIČ: ${v('${p}Dic')}'),
      ];
    }
    doc.addPage(pw.MultiPage(pageFormat:PdfPageFormat.a4,margin:const pw.EdgeInsets.all(30),theme:pw.ThemeData.withFont(base:font,bold:bold),build:(_)=>[
      pw.Container(decoration:pw.BoxDecoration(color:graphite,borderRadius:pw.BorderRadius.circular(4)),padding:const pw.EdgeInsets.all(16),child:pw.Row(mainAxisAlignment:pw.MainAxisAlignment.spaceBetween,children:[
        pw.Expanded(child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[t('FAKTURA',size:24,strong:true,color:PdfColors.white),t('Doklad za poskytnuté služby',size:9,color:PdfColors.white)])),t(v('number'),size:21,strong:true,color:PdfColors.white),
      ])),pw.SizedBox(height:15),
      pw.Row(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
        pw.Expanded(child:panel('DODAVATEL',[...party('supplier'),t('Nejsem plátce DPH',size:9),pw.SizedBox(height:9),pw.Divider(color:border),t('Platební údaje',size:11,strong:true),
          line('Forma úhrady','Bankovní převod'),if(v('bank').isNotEmpty)line('Banka',v('bank')),if(v('account').isNotEmpty)line('Číslo účtu',v('account'),strong:true),if(v('swift').isNotEmpty)line('SWIFT / BIC',v('swift')),if(iban.isNotEmpty)...[pw.SizedBox(height:5),t('IBAN',size:9),t(displayIban,size:10,strong:true)],
        ])),pw.SizedBox(width:12),
        pw.Expanded(child:pw.Column(children:[panel('ÚDAJE FAKTURY',[line('Datum vystavení',date('issued')),line('Datum splatnosti',date('due'),strong:true),if(vs.isNotEmpty)line('Variabilní symbol',vs,strong:true),line('Měna','CZK')]),pw.SizedBox(height:12),panel('ODBĚRATEL',party('customer'))])),
      ]),pw.SizedBox(height:16),
      pw.Container(color:graphite,padding:const pw.EdgeInsets.all(11),child:pw.Row(children:[pw.Expanded(child:t('FAKTURUJI VÁM',strong:true,color:PdfColors.white)),t('CENA CELKEM',strong:true,color:PdfColors.white)])),
      pw.Container(decoration:pw.BoxDecoration(border:pw.Border.all(color:border,width:0.7)),padding:const pw.EdgeInsets.all(12),child:pw.Row(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[pw.Expanded(child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[t(v('description'),size:11),if(v('period').isNotEmpty)...[pw.SizedBox(height:9),t('Období: ${v('period')}',size:9)]])),pw.SizedBox(width:12),t(amount,size:11,strong:true)])),
      pw.SizedBox(height:14),pw.Align(alignment:pw.Alignment.centerRight,child:pw.Container(width:295,decoration:pw.BoxDecoration(color:pale,border:pw.Border.all(color:graphite),borderRadius:pw.BorderRadius.circular(4)),padding:const pw.EdgeInsets.all(14),child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.end,children:[t('CELKEM K ÚHRADĚ',size:11,strong:true),pw.SizedBox(height:5),t(amount,size:25,strong:true)]))),
      pw.SizedBox(height:18),pw.Divider(color:border),
      pw.Row(crossAxisAlignment:pw.CrossAxisAlignment.start,mainAxisAlignment:pw.MainAxisAlignment.spaceBetween,children:[pw.Expanded(child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[t('Vystavil',strong:true),t(v('issuer').isNotEmpty?v('issuer'):v('supplierName')),if(v('supplierPhone').isNotEmpty)t('Telefon: ${v('supplierPhone')}'),if(v('supplierEmail').isNotEmpty)t('E-mail: ${v('supplierEmail')}')])),
        if(iban.isNotEmpty&&validIban(iban))pw.Column(children:[pw.Container(color:PdfColors.white,padding:const pw.EdgeInsets.all(10),child:pw.BarcodeWidget(barcode:pw.Barcode.qrCode(),data:qr,width:100,height:100)),t('QR PLATBA',size:9,strong:true)]),
      ]),
    ]));return doc.save();
  }
  Future<void> monthNotes() async {
    final key=financeKey;
    final f=finance;
    final result=await showDialog<String>(context:context,builder:(_)=>MonthNotes(initial:(f['note']??'').toString()));
    if(result==null)return;
    await widget.prefs.setString(key,jsonEncode({...f,'note':result}));
    if(mounted)setState((){});
  }
  Future<void> editBonus(int d) async {
    final e=entry(d);
    final selected=prefix;
    final result=await editFields('Bonus',{'bonus':(e['bonus']??'').toString()},{'bonus':'Bonus (Kč)'},{'bonus'});
    if(result!=null&&mounted&&prefix==selected)update(d,'bonus',result['bonus']!);
  }
  Future<void> extras(int d) async {
    final e = entry(d);
    final selected = prefix;
    final result = await editFields('Cesta a bonus', {for (final k in [if(showTravel)'travel',if(showBonus)'bonus']) k: (e[k] ?? '').toString()}, {'travel':'Cestovní hodiny','bonus':'Bonus (Kč)'}, {'travel','bonus'});
    if (result != null && mounted && prefix == selected) { if(result.containsKey('travel'))update(d, 'travel', result['travel']!); if(result.containsKey('bonus'))update(d, 'bonus', result['bonus']!); }
  }


  static const months = [
    'Leden',
    'Únor',
    'Březen',
    'Duben',
    'Květen',
    'Červen',
    'Červenec',
    'Srpen',
    'Září',
    'Říjen',
    'Listopad',
    'Prosinec',
  ];

  static const weekdays = [
    'Po', 'Út', 'St', 'Čt', 'Pá', 'So', 'Ne',
  ];

  @override
  void initState() {
    super.initState();

    autoHours =
        widget.prefs.getBool('denik2_autoHours') ?? true;

    try {
      records = Map<String, dynamic>.from(
        jsonDecode(
          widget.prefs.getString('denik2_diary') ?? '{}',
        ),
      );
    } catch (_) {
      records = {};
    }
  }

  String get prefix =>
      '${month.year}-${month.month}-';

  int get days =>
      DateTime(month.year, month.month + 1, 0).day;

  String keyFor(int d) => '$prefix$d';

  Map<String, dynamic> entry(int d) {
    return Map<String, dynamic>.from(
      records[keyFor(d)] ?? {},
    );
  }

  double? parse(String s) {
    final value = s.trim().replaceAll(',', '.');

    if (value.isEmpty) return null;

    final n = double.tryParse(value);

    if (n == null || !n.isFinite || n < 0) {
      return null;
    }

    return n;
  }

  String formatHours(double n) {
    return n
        .toStringAsFixed(6)
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '')
        .replaceAll('.', ',');
  }

  String two(int n) =>
      n.toString().padLeft(2, '0');

  int? parseTime(String s) {
    final match = RegExp(
      r'^(\d{1,2}):(\d{2})$',
    ).firstMatch(s.trim());

    if (match == null) return null;

    final h = int.parse(match.group(1)!);
    final m = int.parse(match.group(2)!);

    if (h > 23 || m > 59) return null;

    return h * 60 + m;
  }

  double? calculateHours(
    String from,
    String to,
  ) {
    final start = parseTime(from);
    final end = parseTime(to);

    if (start == null || end == null) {
      return null;
    }

    int minutes = end - start;

    if (minutes < 0) {
      minutes += 24 * 60;
    }

    return minutes / 60;
  }

  String get total {
    double n = 0;

    for (int d = 1; d <= days; d++) {
      n += parse(
        (entry(d)['h'] ?? '').toString(),
      ) ?? 0;
    }

    return formatHours(n);
  }

  void save() {
    freezeMonthRate();
    widget.prefs.setString(
      'denik2_diary',
      jsonEncode(records),
    );
  }

  void update(
    int d,
    String field,
    String value,
  ) {
    setState(() {
      final e = entry(d);

      e[field] = value;

      if (autoHours &&
          (field == 'from' || field == 'to')) {
        final hours = calculateHours(
          (e['from'] ?? '').toString(),
          (e['to'] ?? '').toString(),
        );

        if (hours != null) {
          e['h'] = formatHours(hours);
        } else if (value.isEmpty) {
          e['h'] = '';
        }
      }

      records[keyFor(d)] = e;
    });

    save();
  }

  void shift(int n) {
    FocusScope.of(context).unfocus();

    setState(() {
      month = DateTime(
        month.year,
        month.month + n,
      );
    });
  }

  void currentMonth() {
    FocusScope.of(context).unfocus();

    setState(() {
      month = DateTime(
        DateTime.now().year,
        DateTime.now().month,
      );
    });
  }

  // KOPIROVANI MESICE DO WHATSAPPU

  Future<void> copyMonth() async {
    FocusScope.of(context).unfocus();

    final text = StringBuffer();

    text.writeln(
      'PRACOVNÍ DENÍK – '
      '${months[month.month - 1].toUpperCase()} '
      '${month.year}',
    );

    text.writeln();

    int count = 0;

    for (int d = 1; d <= days; d++) {
      final e = entry(d);

      final h =
          (e['h'] ?? '').toString().trim();

      final from =
          (e['from'] ?? '').toString().trim();

      final to =
          (e['to'] ?? '').toString().trim();

      final note =
          (e['note'] ?? '').toString().trim();

      if (h.isEmpty &&
          from.isEmpty &&
          to.isEmpty &&
          note.isEmpty && (e['travel'] ?? '').toString().isEmpty && (e['bonus'] ?? '').toString().isEmpty) {
        continue;
      }

      final date = DateTime(
        month.year,
        month.month,
        d,
      );

      final day = weekdays[date.weekday - 1];

      final time = from.isEmpty && to.isEmpty
          ? '–'
          : '${from.isEmpty ? "?" : from}'
            '–${to.isEmpty ? "?" : to}';

      final hours = h.isEmpty ? '–' : '$h h';

      text.writeln(
        '$d.${month.month}. $day | '
        '$time | $hours | '
        '${note.isEmpty ? "–" : note} | cesta: ${e['travel'] ?? '0'} h | bonus: ${e['bonus'] ?? '0'} Kč',
      );

      count++;
    }

    if (count == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Tento měsíc je prázdný.'),
        ),
      );

      return;
    }

    text.writeln();
    text.writeln('CELKEM: $total h');
    text.writeln('Práce bez cesty: ${formatHours(actualWork)} h');
    text.writeln('Cesta v rámci směny: ${formatHours(paidTravel)} h');
    if(invalidTravel)text.writeln('POZOR: některé cestovní hodiny překračují délku směny.');
    text.writeln('Bonus: ${formatHours(sumField('bonus'))} Kč');
    text.writeln('Odhad: ${earnings.toStringAsFixed(2)} Kč');
    text.writeln(finance['note'] ?? '');

    await Clipboard.setData(
      ClipboardData(text: text.toString()),
    );

    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Měsíc zkopírován! '
          'Nyní ho můžeš vložit do WhatsAppu.',
        ),
      ),
    );
  }

  // NASTAVENI

  Future<void> openSettings() async {
    FocusScope.of(context).unfocus();
    await showDialog<void>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,refresh){
      Widget toggle(String label,String key,bool value) => SwitchListTile(title:Text(label),value:value,onChanged:(v) async { await preference(key,v); if(ctx.mounted) refresh((){}); });
      return AlertDialog(title:const Text('Nastavení'),content:SizedBox(width:480,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        const Text('Pracovní doba',style:TextStyle(fontWeight:FontWeight.bold)),
        SwitchListTile(title:const Text('Automatický výpočet hodin'),subtitle:const Text('Nové úpravy časů automaticky vypočítají hodiny.'),value:autoHours,onChanged:(v) async {setState(()=>autoHours=v);await widget.prefs.setBool('denik2_autoHours',v);if(ctx.mounted) refresh((){});}),
        toggle('Společný výběr času od–do','jointTime',jointTime),
        toggle('Přesné minuty (jinak 00/30)','exactMinutes',exactMinutes),
        toggle('Nabízet aktuální čas','offerNow',offerNow),
        const Divider(),const Text('Finance',style:TextStyle(fontWeight:FontWeight.bold)),
        toggle('Zobrazovat cestovní hodiny','showTravel',showTravel),
        toggle('Zobrazovat bonusy','showBonus',showBonus),
        toggle('Zobrazovat výdělek','showEarnings',showEarnings),
        ListTile(title:const Text('Hodinová sazba a cestovné'),subtitle:Text('${formatHours(monthRate)} Kč/h • cesta ${formatHours(monthTravelPercent)} %'),onTap:() async {
          final key=financeKey;
          final old=finance;
          final result=await editFields('Sazby – ${months[month.month-1]} ${month.year}',{'rate':formatHours(monthRate),'percent':formatHours(monthTravelPercent)},{'rate':'Práce (Kč/h)','percent':'Cestovné (%)'},{'rate','percent'});
          if(result==null)return;
          final rate=parse(result['rate']!);
          final percent=parse(result['percent']!);
          if(rate==null||percent==null||percent>100){
            if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Zadej platnou sazbu a cestovné od 0 do 100 %.')));
            return;
          }
          await widget.prefs.setString(key,jsonEncode({...old,'rate':formatHours(rate),'travelRate':formatHours(rate*percent/100),'travelPercent':formatHours(percent)}));
          await widget.prefs.setString('denik2_defaultRate',formatHours(rate));
          await widget.prefs.setString('denik2_travelPercent',formatHours(percent));
          if(mounted)setState((){});if(ctx.mounted)refresh((){});
        }),
        const Padding(padding:EdgeInsets.symmetric(horizontal:16),child:Text('Platí pro vybraný měsíc a jako výchozí sazba pro nové měsíce. Ostatní uložené měsíce se nemění.',style:TextStyle(fontSize:12))),
        const Divider(),const Text('Vzhled',style:TextStyle(fontWeight:FontWeight.bold)),
        DropdownButtonFormField<ThemeMode>(value:themePreference.value,decoration:const InputDecoration(labelText:'Barevný režim'),items:const [
          DropdownMenuItem(value:ThemeMode.system,child:Text('Podle systému')),
          DropdownMenuItem(value:ThemeMode.light,child:Text('Světlý')),
          DropdownMenuItem(value:ThemeMode.dark,child:Text('Tmavý')),
        ],onChanged:(v) async {if(v==null)return;await widget.prefs.setString('denik2_theme',v.name);themePreference.value=v;if(ctx.mounted)refresh((){});}),
        const Divider(),const Text('Fakturace a data',style:TextStyle(fontWeight:FontWeight.bold)),
        ListTile(title:const Text('Fakturační údaje'),leading:const Icon(Icons.receipt_long),onTap:invoiceSettings),
        const Divider(),
        ListTile(title:const Text('Uložit zálohu do souboru'),leading:const Icon(Icons.save_alt),onTap:backupFile),
        ListTile(title:const Text('Obnovit ze souboru'),leading:const Icon(Icons.folder_open),onTap:(){Navigator.pop(ctx);restoreFile();}),
        ListTile(title:const Text('Kopírovat zálohu'),leading:const Icon(Icons.download),onTap:backup),
        ListTile(title:const Text('Obnovit zálohu'),leading:const Icon(Icons.upload),onTap:() {Navigator.pop(ctx);restore();}),
      ]))),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Hotovo'))]);
    }));
  }

  Future<void> pickShift(int d) async {
    final selected=prefix;
    final e=entry(d);
    final result=await showModalBottomSheet<List<String>>(context:context,isScrollControlled:true,showDragHandle:true,builder:(_)=>ShiftSheet(
      from:parseTime((e['from']??'').toString())??420,
      to:parseTime((e['to']??'').toString())??900,
      exact:exactMinutes,offerNow:offerNow,
    ));
    if(result==null||!mounted||prefix!=selected)return;
    setState((){
      e['from']=result[0];e['to']=result[1];
      if(autoHours)e['h']=result[0].isEmpty?'':formatHours(calculateHours(result[0],result[1])??0);
      records[keyFor(d)]=e;
    });
    save();
  }
  // VYBER CASU

  Future<void> pickTime(
    int d,
    String field,
  ) async {
    FocusScope.of(context).unfocus();
    if(jointTime){await pickShift(d);return;}

    final selectedMonth = prefix;
    final e = entry(d);

    final old = (e[field] ?? '').toString();
    final minutes = parseTime(old);

    final initial = minutes != null
        ? TimeOfDay(
            hour: minutes ~/ 60,
            minute: minutes % 60,
          )
        : TimeOfDay(
            hour: field == 'from' ? 7 : 15,
            minute: 0,
          );

    final result = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) {
        return TimeWheelSheet(
          initial: initial,
          title: field == 'from'
              ? 'Začátek směny'
              : 'Konec směny',
        );
      },
    );

    if (!mounted ||
        result == null ||
        prefix != selectedMonth) {
      return;
    }

    if (result == 'clear') {
      update(d, field, '');
      return;
    }

    if (result.startsWith('keyboard:')) {
      final value = result.substring(9);
      final selected = parseTime(value);

      final keyboardInitial = selected != null
          ? TimeOfDay(
              hour: selected ~/ 60,
              minute: selected % 60,
            )
          : initial;

      final picked = await showTimePicker(
        context: context,
        initialTime: keyboardInitial,
        initialEntryMode: TimePickerEntryMode.input,
        helpText: field == 'from'
            ? 'Začátek směny'
            : 'Konec směny',
        hourLabelText: 'Hodiny',
        minuteLabelText: 'Minuty',
        cancelText: 'Zrušit',
        confirmText: 'Potvrdit',
        builder: (context, child) {
          return MediaQuery(
            data: MediaQuery.of(context).copyWith(
              alwaysUse24HourFormat: true,
            ),
            child: child!,
          );
        },
      );

      if (!mounted ||
          picked == null ||
          prefix != selectedMonth) {
        return;
      }

      update(
        d,
        field,
        '${two(picked.hour)}:${two(picked.minute)}',
      );

      return;
    }

    update(d, field, result);
  }

  Widget timeButton(
    int d,
    String field,
    String value,
  ) {
    return SizedBox(
      height: 38,
      width: 78,
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          padding: EdgeInsets.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
          ),
        ),
        onPressed: () => pickTime(d, field),
        child: Text(
          value.isEmpty
              ? (field == 'from' ? 'Od' : 'Do')
              : value,
          style: const TextStyle(fontSize: 13),
        ),
      ),
    );
  }

  InputDecoration fieldDecoration(String hint) {
    return InputDecoration(
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
      ),
      hintText: hint,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: 7,
        vertical: 12,
      ),
    );
  }

  // HLAVNI OBRAZOVKA

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Pracovní deník 2.0',
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.bold,
          ),
        ),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'Další funkce',
            onSelected: (v) {
              switch (v) {
                case 'notes': monthNotes(); break;
                case 'invoice': invoice(); break;
                case 'history': showInvoices(); break;
                case 'copy': copyMonth(); break;
                case 'today': currentMonth(); break;
                case 'backup': backup(); break;
                case 'restore': restore(); break;
                case 'settings': openSettings(); break;
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value:'notes',child:Text('Poznámky měsíce')),
              PopupMenuItem(value:'invoice',child:Text('Vystavit fakturu')),
              PopupMenuItem(value:'history',child:Text('Historie faktur')),
              PopupMenuItem(value:'copy',child:Text('Kopírovat měsíc')),
              PopupMenuItem(value:'today',child:Text('Aktuální měsíc')),
              PopupMenuDivider(),
              PopupMenuItem(value:'backup',child:Text('Kopírovat zálohu')),
              PopupMenuItem(value:'restore',child:Text('Obnovit zálohu')),
              PopupMenuDivider(),
              PopupMenuItem(value:'settings',child:Text('Nastavení')),
            ],
          ),
        ],
      ),

      body: SafeArea(
        child: Column(
          children: [

            // PREPINANI MESICU

            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 8,
                vertical: 6,
              ),
              child: Row(
                mainAxisAlignment:
                    MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    onPressed: () => shift(-1),
                    icon: const Icon(
                      Icons.chevron_left,
                      size: 30,
                    ),
                  ),

                  Text(
                    '${months[month.month - 1]} '
                    '${month.year}',
                    style: Theme.of(context)
                        .textTheme.titleLarge,
                  ),

                  IconButton(
                    onPressed: () => shift(1),
                    icon: const Icon(
                      Icons.chevron_right,
                      size: 30,
                    ),
                  ),
                ],
              ),
            ),

            // MESICNI SOUCET

            Card(
              margin: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 8,
              ),
              color: colors.primaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Celkem za měsíc',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),

                    Text(
                      '$total h',
                      style: const TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
            ),

            if (showEarnings || showTravel || showBonus) Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Text([if(showTravel) 'Práce: ${formatHours(actualWork)} h • Cesta: ${formatHours(paidTravel)} h',if(showBonus) 'Bonus: ${formatHours(sumField('bonus'))} Kč',if(showEarnings) 'Odhad: ${earnings.toStringAsFixed(2)} Kč'].join(' • '))),
            // KOPIROVAT MESIC

            Padding(
              padding: const EdgeInsets.fromLTRB(
                12, 2, 12, 6,
              ),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.tonalIcon(
                  onPressed: copyMonth,
                  icon: const Icon(Icons.copy),
                  label: const Text(
                    'Kopírovat měsíc jako text',
                  ),
                ),
              ),
            ),

            // STAV AUTOMATIKY

            Padding(
              padding: const EdgeInsets.fromLTRB(
                10, 4, 10, 8,
              ),
              child: Row(
                mainAxisAlignment:
                    MainAxisAlignment.center,
                children: [
                  Icon(
                    autoHours
                        ? Icons.auto_awesome
                        : Icons.edit,
                    size: 15,
                    color: colors.primary,
                  ),

                  const SizedBox(width: 5),

                  Text(
                    autoHours
                        ? 'Automatický výpočet zapnutý'
                        : 'Ruční zadávání hodin',
                    style: const TextStyle(
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),

            if(invalidTravel) Padding(padding:const EdgeInsets.symmetric(horizontal:12,vertical:4),child:Text('Pozor: cesta nesmí být delší než směna. Výdělek je zatím pouze orientační.',style:TextStyle(color:colors.error,fontSize:12))),
            // HLAVICKA TABULKY

            Padding(
              padding: EdgeInsets.fromLTRB(
                8, 6, 8, 6,
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: 47,
                    child: Text(
                      'Datum',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                  ),

                  SizedBox(
                    width: 78,
                    child: Text(
                      'Čas od–do',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                  ),

                  SizedBox(width: 6),

                  SizedBox(
                    width: 65,
                    child: Text(
                      'Hodiny',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                  ),

                  SizedBox(width: 6),

                  if(showTravel)...[
                    const SizedBox(width:50,child:Text('Cesta',style:TextStyle(fontSize:12,fontWeight:FontWeight.bold))),
                    const SizedBox(width:6),
                  ],
                  Expanded(
                    child: Text(
                      'Kde / co',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ),
            ),

            const Divider(height: 1),

            // SEZNAM DNI

            Expanded(
              child: ListView.separated(
                key: ValueKey(prefix),
                itemCount: days,

                separatorBuilder: (context, i) {
                  return const Divider(height: 1);
                },

                itemBuilder: (context, i) {
                  final d = i + 1;

                  final date = DateTime(
                    month.year,
                    month.month,
                    d,
                  );

                  final e = entry(d);

                  final h =
                      (e['h'] ?? '').toString();

                  final note =
                      (e['note'] ?? '').toString();

                  final from =
                      (e['from'] ?? '').toString();

                  final to =
                      (e['to'] ?? '').toString();

                  final hasTimes =
                      calculateHours(from, to) != null;

                  final locked = autoHours && hasTimes;

                  final weekend = date.weekday >= 6;

                  final today = DateTime.now();

                  final isToday =
                      date.year == today.year &&
                      date.month == today.month &&
                      date.day == today.day;

                  return Container(
                    color: isToday
                        ? colors.primaryContainer
                            .withAlpha(80)
                        : null,

                    padding:
                        const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 8,
                    ),

                    child: Row(
                      children: [

                        // DATUM

                        SizedBox(
                          width: 47,
                          child: Column(
                            crossAxisAlignment:
                                CrossAxisAlignment.start,
                            children: [
                              Text(
                                '$d.${month.month}.',
                                style: TextStyle(
                                  fontWeight:
                                      FontWeight.bold,
                                  fontSize: 14,
                                  color: weekend
                                      ? Colors.orange
                                      : null,
                                ),
                              ),

                              Text(
                                weekdays[
                                    date.weekday - 1],
                                style: TextStyle(
                                  fontSize: 12,
                                  color: weekend
                                      ? Colors.orange
                                      : Colors.grey,
                                ),
                              ),
                            ],
                          ),
                        ),

                        // CAS OD DO

                        SizedBox(
                          width: 78,
                          child: Column(
                            children: [
                              timeButton(
                                d, 'from', from,
                              ),

                              const SizedBox(height: 4),

                              timeButton(
                                d, 'to', to,
                              ),
                            ],
                          ),
                        ),

                        const SizedBox(width: 6),

                        // HODINY

                        SizedBox(
                          width: 65,
                          child: locked
                              ? Container(
                                  padding:
                                      const EdgeInsets
                                          .symmetric(
                                    vertical: 13,
                                    horizontal: 5,
                                  ),

                                  decoration:
                                      BoxDecoration(
                                    color: colors
                                        .secondaryContainer,
                                    borderRadius:
                                        BorderRadius
                                            .circular(8),
                                  ),

                                  child: Text(
                                    h,
                                    textAlign:
                                        TextAlign.center,
                                    style:
                                        const TextStyle(
                                      fontSize: 14,
                                      fontWeight:
                                          FontWeight.bold,
                                    ),
                                  ),
                                )
                              : TextFormField(
                                  key: ValueKey(
                                    '${keyFor(d)}-hours',
                                  ),

                                  initialValue: h,

                                  keyboardType:
                                      const TextInputType
                                          .numberWithOptions(
                                    decimal: true,
                                  ),

                                  inputFormatters: [
                                    FilteringTextInputFormatter
                                        .allow(
                                      RegExp(r'[0-9,.]'),
                                    ),
                                  ],

                                  textAlign:
                                      TextAlign.center,

                                  style:
                                      const TextStyle(
                                    fontSize: 14,
                                  ),

                                  decoration:
                                      fieldDecoration('0'),

                                  onChanged: (v) {
                                    update(d, 'h', v);
                                  },
                                ),
                        ),

                        const SizedBox(width: 6),

                        if(showTravel)...[
                          SizedBox(width:50,child:TextFormField(
                            key:ValueKey('${keyFor(d)}-travel'),
                            initialValue:(e['travel']??'').toString(),
                            keyboardType:const TextInputType.numberWithOptions(decimal:true),
                            inputFormatters:[FilteringTextInputFormatter.allow(RegExp(r'[0-9,.]'))],
                            textAlign:TextAlign.center,
                            style:const TextStyle(fontSize:13),
                            decoration:fieldDecoration('0').copyWith(
                              errorText:((e['travel']??'').toString().isNotEmpty && (parse((e['travel']??'').toString())==null || (parse((e['travel']??'').toString())??0)>(parse(h)??0)))?'Max. $h':null,
                              errorStyle:const TextStyle(fontSize:9),
                            ),
                            onChanged:(v)=>update(d,'travel',v),
                          )),
                          const SizedBox(width:6),
                        ],
                        if(showBonus) IconButton(tooltip:'Bonus',onPressed:()=>editBonus(d),icon:const Icon(Icons.more_vert),constraints:const BoxConstraints(minWidth:24,minHeight:40),padding:EdgeInsets.zero),
                        // POZNAMKA

                        Expanded(
                          child: TextFormField(
                            key: ValueKey(
                              '${keyFor(d)}-note',
                            ),

                            initialValue: note,

                            minLines: 2,
                            maxLines: 5,

                            style: const TextStyle(
                              fontSize: 14,
                            ),

                            decoration:
                                fieldDecoration(
                              'Kde / co',
                            ),

                            onChanged: (v) {
                              update(d, 'note', v);
                            },
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),

            const Divider(height: 1),

            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                'Záznamy se ukládají automaticky.',
                style: TextStyle(
                  fontSize: 11,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ROLOVACI VYBER CASU

class TimeWheelSheet extends StatefulWidget {
  final TimeOfDay initial;
  final String title;

  const TimeWheelSheet({
    super.key,
    required this.initial,
    required this.title,
  });

  @override
  State<TimeWheelSheet> createState() =>
      _TimeWheelSheetState();
}

class _TimeWheelSheetState
    extends State<TimeWheelSheet> {

  late int selectedHour;
  late int selectedMinute;

  late FixedExtentScrollController hourController;
  late FixedExtentScrollController minuteController;

  @override
  void initState() {
    super.initState();

    selectedHour = widget.initial.hour;
    selectedMinute = widget.initial.minute;

    hourController = FixedExtentScrollController(
      initialItem: selectedHour,
    );

    minuteController = FixedExtentScrollController(
      initialItem: selectedMinute,
    );
  }

  @override
  void dispose() {
    hourController.dispose();
    minuteController.dispose();
    super.dispose();
  }

  String two(int n) =>
      n.toString().padLeft(2, '0');

  String get selectedTime =>
      '${two(selectedHour)}:${two(selectedMinute)}';

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return SafeArea(
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            16, 0, 16, 16,
          ),

          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [

              // TITULEK A KLAVESNICE

              Row(
                mainAxisAlignment:
                    MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    widget.title,
                    style: Theme.of(context)
                        .textTheme.titleLarge,
                  ),

                  IconButton(
                    tooltip: 'Zadat klávesnicí',
                    onPressed: () {
                      Navigator.pop(
                        context,
                        'keyboard:$selectedTime',
                      );
                    },
                    icon: const Icon(Icons.keyboard),
                  ),
                ],
              ),

              const SizedBox(height: 12),

              // VELKY NAHLED CASU

              Text(
                selectedTime,
                style: const TextStyle(
                  fontSize: 40,
                  fontWeight: FontWeight.bold,
                ),
              ),

              const SizedBox(height: 12),

              const Row(
                mainAxisAlignment:
                    MainAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 100,
                    child: Text(
                      'Hodiny',
                      textAlign: TextAlign.center,
                    ),
                  ),

                  SizedBox(width: 20),

                  SizedBox(
                    width: 100,
                    child: Text(
                      'Minuty',
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],
              ),

              // KOLECKA

              SizedBox(
                height: 180,
                child: Row(
                  mainAxisAlignment:
                      MainAxisAlignment.center,
                  children: [

                    // HODINY

                    SizedBox(
                      width: 100,
                      child: CupertinoPicker(
                        scrollController:
                            hourController,

                        itemExtent: 44,
                        looping: true,

                        onSelectedItemChanged: (v) {
                          setState(() {
                            selectedHour = v;
                          });
                        },

                        children: List.generate(
                          24,
                          (i) => Center(
                            child: Text(
                              two(i),
                              style: TextStyle(
                                fontSize: 28,
                                color: colors.onSurface,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(
                      width: 20,
                      child: Center(
                        child: Text(
                          ':',
                          style: TextStyle(
                            fontSize: 28,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),

                    // MINUTY

                    SizedBox(
                      width: 100,
                      child: CupertinoPicker(
                        scrollController:
                            minuteController,

                        itemExtent: 44,
                        looping: true,

                        onSelectedItemChanged: (v) {
                          setState(() {
                            selectedMinute = v;
                          });
                        },

                        children: List.generate(
                          60,
                          (i) => Center(
                            child: Text(
                              two(i),
                              style: TextStyle(
                                fontSize: 28,
                                color: colors.onSurface,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 12),

              // POTVRDIT

              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () {
                    Navigator.pop(
                      context,
                      selectedTime,
                    );
                  },
                  child: const Text('Potvrdit'),
                ),
              ),

              // RUCNI ZADAVANI

              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () {
                    Navigator.pop(
                      context,
                      'keyboard:$selectedTime',
                    );
                  },
                  icon: const Icon(Icons.keyboard),
                  label: const Text(
                    'Zadat čas klávesnicí',
                  ),
                ),
              ),

              // VYMAZAT CAS

              TextButton(
                onPressed: () {
                  Navigator.pop(context, 'clear');
                },
                child: const Text('Vymazat čas'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ShiftSheet extends StatefulWidget {
  final int from,to;
  final bool exact,offerNow;
  const ShiftSheet({super.key,required this.from,required this.to,required this.exact,required this.offerNow});
  @override State<ShiftSheet> createState()=>_ShiftSheetState();
}
class _ShiftSheetState extends State<ShiftSheet>{
  late int from=widget.from,to=widget.to;
  bool keyboard=false;
  late final TextEditingController fc=TextEditingController(text:fmt(from)),tc=TextEditingController(text:fmt(to));
  String fmt(int n)=>'${(n~/60).toString().padLeft(2,'0')}:${(n%60).toString().padLeft(2,'0')}';
  int? read(String s){final p=s.split(':');if(p.length!=2)return null;final h=int.tryParse(p[0]),m=int.tryParse(p[1]);return h==null||m==null||h<0||h>23||m<0||m>59?null:h*60+m;}
  void change(bool start,int n){setState((){if(start){from=n;fc.text=fmt(n);}else{to=n;tc.text=fmt(n);}});}
  @override void dispose(){fc.dispose();tc.dispose();super.dispose();}
  Widget wheel(bool start){
    final n=start?from:to;
    final minutes=widget.exact?List<int>.generate(60,(i)=>i):[0,30,if(n%60!=0&&n%60!=30)n%60]..sort();
    return Expanded(child:Column(children:[
      Text(start?'Začátek směny':'Konec směny'),
      Text(fmt(n),style:Theme.of(context).textTheme.headlineSmall),
      if(keyboard) TextField(controller:start?fc:tc,keyboardType:TextInputType.datetime,onChanged:(_)=>setState((){}),decoration:const InputDecoration(hintText:'HH:MM'))
      else SizedBox(height:150,child:Row(children:[
        Expanded(child:CupertinoPicker(key:ValueKey('h-$start-$keyboard'),scrollController:FixedExtentScrollController(initialItem:n~/60),itemExtent:40,onSelectedItemChanged:(v)=>change(start,v*60+(start?from:to)%60),children:List.generate(24,(i)=>Center(child:Text(i.toString().padLeft(2,'0')))))),
        Expanded(child:CupertinoPicker(key:ValueKey('m-$start-${minutes.length}'),scrollController:FixedExtentScrollController(initialItem:minutes.indexOf(n%60)),itemExtent:40,onSelectedItemChanged:(v)=>change(start,((start?from:to)~/60)*60+minutes[v]),children:minutes.map((i)=>Center(child:Text(i.toString().padLeft(2,'0')))).toList())),
      ])),
      if(widget.offerNow) TextButton(onPressed:(){final now=TimeOfDay.now();change(start,now.hour*60+now.minute);},child:const Text('Aktuální čas')),
    ]));
  }
  @override Widget build(BuildContext context){
    final a=keyboard?read(fc.text):from,b=keyboard?read(tc.text):to;
    final valid=a!=null&&b!=null;
    final length=valid?((b-a+1440)%1440)/60:0.0;
    return SafeArea(child:Padding(padding:EdgeInsets.fromLTRB(16,0,16,16+MediaQuery.viewInsetsOf(context).bottom),child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
      Row(children:[const Expanded(child:Text('Čas směny',style:TextStyle(fontSize:22,fontWeight:FontWeight.bold))),IconButton(tooltip:'Klávesnice / kolečka',icon:Icon(keyboard?Icons.schedule:Icons.keyboard),onPressed:(){if(keyboard){final x=read(fc.text),y=read(tc.text);if(x==null||y==null)return;from=x;to=y;}setState(()=>keyboard=!keyboard);})]),
      Row(children:[wheel(true),const SizedBox(width:12),wheel(false)]),
      const Divider(),
      Text('Délka směny: ${length.toStringAsFixed(2).replaceAll('.',',')} h'),
      if(valid&&b<a)const Text('Směna pokračuje přes půlnoc.'),
      FilledButton(onPressed:valid?()=>Navigator.pop(context,[fmt(a),fmt(b)]):null,child:const Text('Potvrdit čas směny')),
      TextButton(onPressed:()=>Navigator.pop(context,['','']),child:const Text('Vymazat oba časy')),
    ]))));
  }
}

class MonthNotes extends StatefulWidget {
  final String initial;
  const MonthNotes({super.key,required this.initial});
  @override State<MonthNotes> createState()=>_MonthNotesState();
}
class _MonthNotesState extends State<MonthNotes>{
  late final TextEditingController controller=TextEditingController(text:widget.initial);
  @override void dispose(){controller.dispose();super.dispose();}
  @override Widget build(BuildContext context)=>AlertDialog(title:const Text('Poznámkový blok měsíce'),content:SizedBox(width:560,child:TextField(controller:controller,minLines:8,maxLines:14,keyboardType:TextInputType.multiline,decoration:const InputDecoration(hintText:'Zakázky, úkoly, materiál, připomínky…',border:OutlineInputBorder()))),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Zrušit')),TextButton(onPressed:()=>Clipboard.setData(ClipboardData(text:controller.text)),child:const Text('Kopírovat')),FilledButton(onPressed:()=>Navigator.pop(context,controller.text),child:const Text('Uložit'))]);
}

class InvoiceEditor extends StatefulWidget {
  final Map<String,String> initial;
  final bool settingsOnly;
  final SharedPreferences prefs;
  const InvoiceEditor({super.key,required this.initial,required this.prefs,this.settingsOnly=false});
  @override State<InvoiceEditor> createState()=>_InvoiceEditorState();
}
class _InvoiceEditorState extends State<InvoiceEditor>{
  late final Map<String,TextEditingController> fields={for(final e in widget.initial.entries)e.key:TextEditingController(text:e.value)};
  late bool autoVs=widget.initial['vs']==(widget.initial['number']??'').replaceAll(RegExp(r'[^0-9]'),'');
  bool catVisible=true;
  int catReset=0;
  @override void dispose(){for(final c in fields.values){c.dispose();}super.dispose();}
  Widget input(String key,String label,{String? hint,TextInputType? type,int lines=1,ValueChanged<String>? change})=>Padding(padding:const EdgeInsets.only(bottom:10),child:TextField(controller:fields[key],keyboardType:type,maxLines:lines,onChanged:change,decoration:InputDecoration(labelText:label,hintText:hint,border:const OutlineInputBorder())));
  Widget section(String title,List<Widget> children)=>Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[Text(title,style:Theme.of(context).textTheme.titleMedium),const SizedBox(height:12),...children])));
  List<Widget> party(String p)=>[input('${p}Name','Jméno / název firmy'),input('${p}Street','Ulice a číslo popisné'),input('${p}City','Město'),input('${p}Zip','PSČ'),input('${p}Country','Stát'),input('${p}Ico','IČO'),input('${p}Dic','DIČ (nepovinné)'),input('${p}Email','E-mail (nepovinné)',type:TextInputType.emailAddress),if(p=='supplier')input('${p}Phone','Telefon (nepovinné)',type:TextInputType.phone)];
  @override Widget build(BuildContext context)=>Dialog.fullscreen(child:Scaffold(
    appBar:AppBar(title:Text(widget.settingsOnly?'Fakturační údaje':'Nová faktura'),leading:IconButton(icon:const Icon(Icons.close),onPressed:()=>Navigator.pop(context)),actions:[
      IconButton(tooltip:catVisible?'Skrýt kočičáka':'Zobrazit kočičáka',icon:Icon(catVisible?Icons.pets:Icons.visibility_off),onPressed:()=>setState(()=>catVisible=!catVisible)),
      IconButton(tooltip:'Obnovit polohu a velikost kočičáka',icon:const Icon(Icons.restart_alt),onPressed:(){widget.prefs.remove('denik2_catLayout');setState((){catVisible=true;catReset++;});}),
    ]),
    body:SafeArea(child:Stack(children:[Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:800),child:ListView(padding:const EdgeInsets.all(12),children:[
      if(!widget.settingsOnly)section('Údaje faktury',[
        input('number','Číslo faktury',hint:'10/2026',change:(v){if(autoVs)fields['vs']!.text=v.replaceAll(RegExp(r'[^0-9]'),'');}),
        input('issued','Datum vystavení',hint:'RRRR-MM-DD',type:TextInputType.datetime),
        input('due','Datum splatnosti',hint:'RRRR-MM-DD',type:TextInputType.datetime),
        const Text('Neplátce DPH'),
      ]),
      section('Dodavatel',party('supplier')),
      section('Odběratel',party('customer')),
      section('Platební údaje',[
        input('bank','Název banky (nepovinné)'),
        input('account','Číslo účtu',hint:'123456789/0100'),
        input('iban','IBAN',hint:'CZ… (lze dopočítat z českého účtu)'),
        input('swift','SWIFT / BIC'),
        if(!widget.settingsOnly)...[
          SwitchListTile(title:const Text('Variabilní symbol podle čísla faktury'),value:autoVs,onChanged:(v)=>setState((){autoVs=v;if(v)fields['vs']!.text=fields['number']!.text.replaceAll(RegExp(r'[^0-9]'),'');})),
          input('vs','Variabilní symbol (max. 10 číslic)',hint:'102026',type:TextInputType.number,change:(_){if(autoVs)setState(()=>autoVs=false);}),
        ],
      ]),
      if(!widget.settingsOnly)section('Fakturovaná služba',[input('description','Popis služby',lines:3),input('period','Fakturované období (nepovinné)'),input('issuer','Vystavil (nepovinné)'),input('amount','Celkem k úhradě (Kč)',type:const TextInputType.numberWithOptions(decimal:true))]),
      FilledButton.icon(onPressed:()=>Navigator.pop(context,{for(final e in fields.entries)e.key:e.value.text.trim()}),icon:const Icon(Icons.save),label:Text(widget.settingsOnly?'Uložit údaje':'Uložit fakturu a vytvořit PDF')),
      const SizedBox(height:20),
    ]))),if(catVisible)CatOverlay(key:ValueKey(catReset),prefs:widget.prefs)]))));
}

class CatOverlay extends StatefulWidget {
  final SharedPreferences prefs;
  const CatOverlay({super.key,required this.prefs});
  @override State<CatOverlay> createState()=>_CatOverlayState();
}
class _CatOverlayState extends State<CatOverlay>{
  double nx=1,ny=0,factor=1;
  double startSize=1;
  Offset startFocal=Offset.zero,startPos=Offset.zero;
  @override void initState(){
    super.initState();
    try{
      final m=jsonDecode(widget.prefs.getString('denik2_catLayout')??'{}') as Map;
      nx=(m['x'] as num?)?.toDouble()??1;
      ny=(m['y'] as num?)?.toDouble()??0;
      factor=(m['scale'] as num?)?.toDouble()??1;
    }catch(_){}
  }
  void persist()=>widget.prefs.setString('denik2_catLayout',jsonEncode({'x':nx,'y':ny,'scale':factor}));
  @override Widget build(BuildContext context)=>LayoutBuilder(builder:(context,c){
    final w=c.maxWidth,h=c.maxHeight;
    final limit=math.max(1.0,math.min(w,h));
    final base=w>=1100?math.min((w-820)/2-12,320.0):w>=700?160.0:100.0;
    final minSize=math.min(64.0,limit);
    final maxSize=math.min(limit,520.0);
    final size=(base*factor).clamp(minSize,maxSize).toDouble();
    final dx=math.max(0.0,w-size),dy=math.max(0.0,h-size);
    final x=nx.clamp(0,1)*dx,y=ny.clamp(0,1)*dy;
    void resize(double desired){
      final next=desired.clamp(minSize,maxSize).toDouble();
      setState(()=>factor=next/base);persist();
    }
    return Stack(children:[
      Positioned(left:x.toDouble(),top:y.toDouble(),width:size,height:size,child:GestureDetector(
        onDoubleTap:(){setState((){nx=1;ny=0;factor=1;});persist();},
        onScaleStart:(d){startFocal=d.focalPoint;startPos=Offset(x.toDouble(),y.toDouble());startSize=size;},
        onScaleUpdate:(d){
          final next=(startSize*d.scale).clamp(minSize,maxSize).toDouble();
          final pos=startPos+d.focalPoint-startFocal;
          final mx=math.max(0.0,w-next),my=math.max(0.0,h-next);
          setState((){factor=next/base;nx=mx==0?0: (pos.dx/mx).clamp(0,1).toDouble();ny=my==0?0:(pos.dy/my).clamp(0,1).toDouble();});
        },
        onScaleEnd:(_)=>persist(),
        child:Stack(fit:StackFit.expand,children:[
          ClipRRect(borderRadius:BorderRadius.circular(14),child:Image.asset('ahoklollmao-cat-jam.gif',fit:BoxFit.contain,semanticLabel:'Tančící kočka')),
          Positioned(bottom:2,right:2,child:Material(color:Colors.black54,borderRadius:BorderRadius.circular(12),child:Row(mainAxisSize:MainAxisSize.min,children:[
            IconButton(tooltip:'Zmenšit kočičáka',visualDensity:VisualDensity.compact,constraints:const BoxConstraints(minWidth:30,minHeight:30),padding:EdgeInsets.zero,iconSize:16,color:Colors.white,icon:const Icon(Icons.remove),onPressed:()=>resize(size/1.2)),
            IconButton(tooltip:'Zvětšit kočičáka',visualDensity:VisualDensity.compact,constraints:const BoxConstraints(minWidth:30,minHeight:30),padding:EdgeInsets.zero,iconSize:16,color:Colors.white,icon:const Icon(Icons.add),onPressed:()=>resize(size*1.2)),
          ]))),
        ]),
      )),
    ]);
  });
}
