import 'dart:async';
import 'package:creator_agent/main.dart';
import 'package:creator_agent/ui/chat_activity.dart';
import 'package:creator_agent/ui/agent_timeline.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'support/p1_bench.dart';

void main(){
 test('activity uses only friendly descriptions',(){
   expect(chatToolActivity('ca_browser_act'), 'Using the browser');
   expect(chatToolActivity('ca_social_search'), 'Searching social platforms');
   expect(chatToolActivity('ca_web_fetch'), 'Reading a web page');
   expect(chatToolActivity('new_private_tool'), 'Working');
 });
 testWidgets('One line follows a live turn and is never a transcript entry',(t)async{
    t.view.devicePixelRatio=1;
    t.view.physicalSize=const Size(1280,760);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final b=await bench();
    final gate=b.kit.gate=Completer<void>();
    b.asks=(_)=>[('ca_web_search',{'query':'pottery'})];
    b.reply=(_)=>'Here is a pottery idea.';
    await t.pumpWidget(CreatorApp(b.ws,controller:b.ctrl));
    await t.pumpAndSettle();
    expect(find.byType(ChatActivity),findsNothing);
    await t.enterText(find.byType(TextField).last,'What are the best thing like what are the best content we can produce today?');
    await t.tap(find.byTooltip('Send message'));
    await t.pump();
    for(var i=0;i<30 && b.log.isEmpty;i++){await t.pump(const Duration(milliseconds:25));}
    await t.pump(const Duration(milliseconds:80));
    expect(b.ctrl.chatActivityFor('home'),'Searching the internet');
    expect(b.ctrl.chatActivityFor('unrelated'),isNull);
    expect(find.byType(ChatActivity),findsOneWidget);
    expect(find.text('Searching the internet'),findsOneWidget);
    final point=t.getTopLeft(find.text('Searching the internet'));
    expect(point.dy,lessThan(t.getTopLeft(find.byType(TextField).last).dy));
    await t.pump(const Duration(milliseconds:450));
    expect(t.getTopLeft(find.text('Searching the internet')),point);
    gate.complete();
    for(var i=0;i<50 && b.ctrl.isBusy('home');i++){await t.pump(const Duration(milliseconds:80));}
    await t.pump(const Duration(milliseconds:120));
    expect(b.ctrl.chatActivityFor('home'),isNull);
    expect(find.byType(ChatActivity),findsNothing);
    expect(b.ws.messages('home').any((m)=>m['body']=='Searching the internet'),isFalse);
    await t.pumpWidget(const SizedBox());
 });
 testWidgets('activity changes in place and honors reduced motion on narrow screens',(t)async{
   Future<void> show(String label,bool still)=>t.pumpWidget(MaterialApp(home:MediaQuery(
     data:MediaQueryData(disableAnimations:still),
     child:Scaffold(body:Align(alignment:Alignment.bottomLeft,child:SizedBox(width:180,child:ChatActivity(label)))))));
   await show('Working',false);
   final start=t.getTopLeft(find.text('Working'));
   await t.pump(const Duration(milliseconds:150));
   expect(t.binding.hasScheduledFrame,isTrue);
   await show('Using the browser',false);
   expect(t.getTopLeft(find.text('Using the browser')),start);
   expect(find.text('Working'),findsNothing);
   await show('Searching social platforms',true);
   await t.pumpAndSettle(const Duration(milliseconds:100),EnginePhase.sendSemanticsUpdate,const Duration(seconds:2));
   expect(t.getTopLeft(find.text('Searching social platforms')),start);
   await t.pumpWidget(const SizedBox());
 });
}
