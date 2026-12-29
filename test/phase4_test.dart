import 'dart:io';
import 'package:creator_agent/engine/creator_ops.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';

void main(){
late Directory dir;
late Workspace w;
late CreatorOps o;
late Data post;
late DateTime clock;
late Lab lab;
void open(){
 w=Workspace.disk(dir.path)..readClock=(()=>clock);
 o=CreatorOps(w,lab:lab);
}
setUp((){
 dir=Directory.systemTemp.createTempSync('p4-');
 clock=DateTime.utc(2026,8,1,12);
 lab=Lab();
 open();
 w.data['timeZoneOffsetMinutes']=0;
 post=w.saveDrafts(source:'My test launch was late.',drafts:{'x':'My launch was late.','linkedin':'I learned a lesson.'},origin:'test',key:'home');
 for(final c in FounderDrafts.draftChannels(post)){w.reviewDraft(post,c,keep:true);}
});
tearDown((){w.dispose();dir.deleteSync(recursive:true);});
Data make({String c='X',String account='alice',int delay=0})=>o.prepare(post,c,account:account,at:clock.add(Duration(minutes:delay)));
test('review is specific, missing identity fails, rejected cannot run',()async{
 expect(()=>make(account:''),throwsStateError);
 final j=make(); final l=make(c:'LinkedIn');
 o.decide(j,'reject');expect(()=>o.decide(j,'approve'),throwsStateError);
 await o.tick();expect(l['state'],'review');expect(lab.sent,0);
});
test('changed payload, identity and media never sent',()async{
 final j=make();o.decide(j,'approve');j['account']='someone';await o.tick();expect(j['state'],'blocked');
 final f=File('${dir.path}/cover.png')..writeAsStringSync('A');
 w.attachDraftFile(post,'X',f.path,role:'cover',rights:'creatorOwned');w.reviewDraft(post,'X',keep:true);
 final v=make();o.decide(v,'approve');f.writeAsStringSync('B');await o.tick();expect(v['state'],'blocked');expect(lab.sent,0);
});
test('lost response survives restart, lookup only, no live data',()async{
 lab.next='lost';final j=make();o.decide(j,'approve');await o.tick();
 expect(j['state'],'uncertain');w.dispose();open();await o.tick();await o.tick();
 expect(o.jobs.single['state'],'rehearsed');expect(lab.sent,1);expect(o.jobs.single['remote'],'lab-1');
 expect(w.rows('releases'),isEmpty);
});
test('missed and paused slots do not run on wake',()async{
 final j=make(delay:5);o.decide(j,'approve');o.pause('account:alice',true);
 clock=clock.add(const Duration(minutes:6));await o.tick();expect(lab.sent,0);
 clock=clock.add(const Duration(hours:1));o.pause('account:alice',false);await o.tick();
 expect(j['state'],'missed');expect(lab.sent,0);
});
}
