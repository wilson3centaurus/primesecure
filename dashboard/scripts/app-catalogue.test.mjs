import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import ts from 'typescript';
import {fileURLToPath} from 'node:url';
const root=path.resolve(path.dirname(fileURLToPath(import.meta.url)),'..');
const code=ts.transpileModule(fs.readFileSync(path.join(root,'src/lib/app-catalogue.ts'),'utf8'),{compilerOptions:{target:ts.ScriptTarget.ES2022,module:ts.ModuleKind.CommonJS}}).outputText;
const m={exports:{}};new Function('require','module','exports',code)(name=>{throw Error('Unexpected import '+name)},m,m.exports);
const c=m.exports;

test('store links resolve to a source and package; anything else is refused',()=>{
  assert.deepEqual(c.parseAppLink('https://play.google.com/store/apps/details?id=com.duolingo&hl=en'),{source:'play',packageName:'com.duolingo'});
  assert.deepEqual(c.parseAppLink(' com.khanacademy.android '),{source:'play',packageName:'com.khanacademy.android'});
  assert.deepEqual(c.parseAppLink('https://f-droid.org/en/packages/org.fossify.calculator/'),{source:'fdroid',packageName:'org.fossify.calculator'});
  assert.deepEqual(c.parseAppLink('https://f-droid.org/packages/org.fossify.calculator'),{source:'fdroid',packageName:'org.fossify.calculator'});
  for(const bad of ['http://play.google.com/store/apps/details?id=com.a.b','https://evil.example/store/apps/details?id=com.a.b','https://play.google.com/store/apps/details?id=../x','notapackage','https://f-droid.org/repo/x.apk'])
    assert.equal(c.parseAppLink(bad),null,bad);
});

test('a Play listing gives title, icon, category, developer, rating and screenshots',()=>{
  const ld={'@type':'SoftwareApplication',name:'Duolingo: Learn Languages',description:'Learn &amp; play',applicationCategory:'EDUCATION',author:{name:'Duolingo'},aggregateRating:{ratingValue:'4.7511'},image:'https://play-lh.googleusercontent.com/abc=s0-br30'};
  const shot='https://play-lh.googleusercontent.com/'+'s'.repeat(30)+'=w526-h296';
  const html=`<script type="application/ld+json">${JSON.stringify(ld)}</script><img src="${shot}"><img src="${shot}">`;
  const l=c.parsePlayListing('com.duolingo',html);
  assert.equal(l.title,'Duolingo: Learn Languages');assert.equal(l.description,'Learn & play');assert.equal(l.category,'Education');
  assert.equal(l.developer,'Duolingo');assert.equal(l.rating,4.8);assert.equal(l.iconUrl,'https://play-lh.googleusercontent.com/abc=s256');
  assert.deepEqual(l.screenshots,[shot]);assert.equal(l.url,'https://play.google.com/store/apps/details?id=com.duolingo');
  assert.equal(c.prettyCategory('GAME_EDUCATIONAL'),'Educational');assert.equal(c.prettyCategory('BOOKS_AND_REFERENCE'),'Books & Reference');
  assert.equal(c.parsePlayListing('com.x.y','<html></html>'),null);
});

test('an F-Droid listing points at the suggested APK on f-droid.org',()=>{
  const html='<meta property="og:title" content="Calculator You | F-Droid - Free and Open Source Android App Repository"><meta property="og:image" content="https://f-droid.org/repo/com.m.c/en-US/icon.png"><div class="package-description"><p>Line one</p><p>Line two</p></div>';
  const l=c.parseFdroidListing('com.m.c',html,{suggestedVersionCode:33,packages:[{versionName:'3.1.2',versionCode:33}]});
  assert.equal(l.title,'Calculator You');assert.equal(l.apkUrl,'https://f-droid.org/repo/com.m.c_33.apk');assert.equal(l.versionName,'3.1.2');
  assert.equal(l.description,'Line one\n\nLine two');assert.equal(l.iconUrl,'https://f-droid.org/repo/com.m.c/en-US/icon.png');
  assert.equal(c.parseFdroidListing('com.m.c',html,{}),null);
});
