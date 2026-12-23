import { createHash } from 'node:crypto';
import { readFileSync, writeFileSync, mkdirSync, rmSync, copyFileSync, cpSync } from 'node:fs';
import { resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
const root=dirname(fileURLToPath(import.meta.url));
const base='https://agent-sentinel-app.pages.dev';
const version=process.env.AGENT_SENTINEL_PUBLIC_VERSION || readFileSync(resolve(root,'../VERSION'),'utf8').trim();
const release='https://github.com/BrunoBacelar/agent-sentinel-releases/releases/tag/v'+version;
const download='https://github.com/BrunoBacelar/agent-sentinel-releases/releases/download/v'+version+'/Agent-Sentinel-'+version+'-macos-arm64.zip';
const read=path=>readFileSync(resolve(root,path),'utf8');
const copy=JSON.parse(read('src/copy.json'));
const catalogue=JSON.parse(read('../AgentSentinelCommerce/catalogue.json'));
if(catalogue.distribution!=='free' || catalogue.sales_enabled || catalogue.offers.length) throw new Error('Public site must use the free catalogue');
const commerce={sales_enabled:false};
const donation=catalogue.donation_url;
if(donation) {
 const url=new URL(donation);
 if(url.protocol!=='https:' || url.hostname!=='ko-fi.com' || url.username || url.password || url.port || url.pathname==='/') throw new Error('Invalid donation URL');
}
const out=resolve(root,'dist');
rmSync(out,{recursive:true,force:true});mkdirSync(out,{recursive:true});
const escape=text=>String(text).replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;');
const stripped=text=>text.replace(/<[^>]+>/g,' ').replace(/\s+/g,' ').trim();
const paths={en:'/',pt:'/pt/',es:'/es/'};
const publisher={'@type':'Organization','@id':base+'/#publisher',name:'Agent Sentinel',url:base+'/',logo:base+'/icon-512.png',email:'bruno_bacelar@outlook.com'};
function structured(t,canonical,facts) {
 const app={'@type':'SoftwareApplication','@id':base+'/#application',name:'Agent Sentinel',url:base+'/',description:t.description,applicationCategory:'UtilitiesApplication',applicationSubCategory:'Developer Tools',operatingSystem:'macOS 14 or later',processorRequirements:'Apple Silicon (arm64)',softwareVersion:version,downloadUrl:download,releaseNotes:release,inLanguage:['pt-PT','en','es'],image:base+'/icon-512.png',publisher:{'@id':base+'/#publisher'},featureList:[t.feature1,t.feature2,t.feature3,t.feature4],softwareRequirements:'Closed-lid features require an authorized system service. Hotspot requires working mobile data and a visible Wi-Fi network.'};
 app.isAccessibleForFree=true;
 app.offers={'@type':'Offer',price:'0',priceCurrency:'EUR',url:download,availability:'https://schema.org/InStock'};
 const faq={'@type':'FAQPage','@id':canonical+'#questions',inLanguage:t.locale,mainEntity:[1,2,3,4,5].map(n=>({'@type':'Question',name:t['q'+n],acceptedAnswer:{'@type':'Answer',text:t['a'+n]}}))};
 return JSON.stringify({'@context':'https://schema.org','@graph':[publisher,{'@type':'WebSite','@id':base+'/#website',url:base+'/',name:'Agent Sentinel',publisher:{'@id':base+'/#publisher'},inLanguage:['pt-PT','en','es']},app,{'@type':'WebPage','@id':canonical+'#page',url:canonical,name:facts?t.productFacts+' — Agent Sentinel':t.pageTitle,inLanguage:t.locale,mainEntity:{'@id':base+'/#application'},isPartOf:{'@id':base+'/#website'},dateModified:'2026-12-12'},...(!facts?[faq]:[])]}).replaceAll('<','\\u003c');
}

function utilityPage(html,t,lang,suffix,title) {
 const home=paths[lang], canonical=base+home+suffix;
 const alternates=Object.entries(paths).map(([code,path])=>'<link rel="alternate" hreflang="'+copy[code].locale+'" href="'+base+path+suffix+'">').join('');
 const options=Object.keys(paths).map(code=>'<option value="'+code+'"'+(code===lang?' selected':'')+'>'+code.toUpperCase()+'</option>').join('');
 const head='<head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>'+escape(title)+' — Agent Sentinel</title><meta name="description" content="'+escape(t.description)+'"><link rel="canonical" href="'+canonical+'">'+alternates+'<link rel="alternate" hreflang="x-default" href="'+base+'/'+suffix+'"><link rel="stylesheet" href="/styles.css"><script src="/app.js" defer></script><meta property="og:title" content="Agent Sentinel"><meta property="og:description" content="'+escape(t.description)+'"><meta property="og:image" content="'+base+'/social-card.png"><meta property="og:url" content="'+canonical+'"><meta name="twitter:card" content="summary_large_image"></head>';
 const factSchema=suffix==='facts/'?'<script type="application/ld+json">'+structured(t,canonical,true)+'</script>':'';
 const header='<header class="masthead wrap"><a class="wordmark" href="'+home+'"><img src="/icon.png" width="38" height="38" alt=""><span>Agent Sentinel.</span></a><nav aria-label="'+t.navigation+'"><a href="'+home+'#how">'+t.navHow+'</a><a href="'+home+'#pricing">'+t.navPricing+'</a><a href="'+home+'#notes">'+t.navNotes+'</a></nav><form id="language-form" class="language-form"><label class="language"><span class="sr-only">'+t.language+'</span><select id="language" aria-label="'+t.language+'">'+options+'</select></label><button type="submit" class="language-apply">'+t.applyLanguage+'</button></form></header>';
 const footer='<footer class="wrap footer"><a href="'+home+'terms/">'+t.termsPage+'</a><a href="'+home+'privacy/">'+t.privacyPage+'</a><a href="/font-licenses/">'+t.licenseInfo+'</a><a href="mailto:bruno_bacelar@outlook.com">bruno_bacelar@outlook.com</a><p class="seller">'+t.sellerLine+'</p><p class="affiliation">'+t.affiliation+'</p></footer>';
 return html.replace(/(<main[^>]*>)<a class="wordmark".*?<\/a>/s,'$1').replace(/<head>.*?<\/head>/s,head.replace('</head>',factSchema+'</head>')).replace('<body>','<body data-page="'+suffix+'">'+header).replace('</body>',footer+'</body>');
}

const expectedKeys=Object.keys(copy.pt).sort();
for(const [lang,t] of Object.entries(copy)) {
 if(JSON.stringify(Object.keys(t).sort())!==JSON.stringify(expectedKeys)) throw new Error('Incomplete language: '+lang);
 const path=paths[lang],home=path,canonical=base+path,factsPath=path+'facts/';
 const languageOptions=Object.keys(paths).map(code=>'<option value="'+code+'"'+(code===lang?' selected':'')+'>'+code.toUpperCase()+'</option>').join('');
 const donationLink=donation?'<a class="text-link" data-donation href="'+escape(donation)+'" target="_blank" rel="noopener noreferrer">'+escape(t.donate)+'</a>':'';
 const values={...t,donationLink,canonical,home,downloadURL:download,languageOptions,releaseURL:release,factsURL:factsPath,installationURL:path+'installation/',termsURL:path+'terms/',privacyURL:path+'privacy/',structuredData:structured(t,canonical,false)};
 let html=read('src/page.html').replace(/\{\{(\w+)\}\}/g,(_,key)=>{if(!(key in values))throw new Error('Missing '+lang+':'+key);return values[key];});
 if(/digitalis|chatgpt\.site|\{\{/.test(html)) throw new Error('Old hostname or unresolved template');
 const target=resolve(out,'.'+path);mkdirSync(target,{recursive:true});writeFileSync(resolve(target,'index.html'),html);
 const factsURL=base+factsPath;
 const facts='<!doctype html><html lang="'+t.locale+'"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>'+escape(t.productFacts)+' — Agent Sentinel</title><meta name="description" content="'+escape(t.description)+'"><link rel="canonical" href="'+factsURL+'"><link rel="stylesheet" href="/styles.css"><script type="application/ld+json">'+structured(t,factsURL,true)+'</script></head><body><main class="wrap facts-page"><a class="wordmark" href="'+home+'"><img src="/icon.png" width="35" height="35" alt="">Agent Sentinel.</a><h1>'+t.productFacts+'</h1><p>'+t.description+'</p><dl><dt>macOS</dt><dd>14+ · Apple Silicon</dd><dt>Codex / Claude Code</dt><dd>'+t.feature1Body+'</dd><dt>'+t.feature4+'</dt><dd>'+t.feature4Body+'</dd><dt>'+t.navPricing+'</dt><dd>0 € · '+t.priceShared+'</dd></dl><p>'+t.a2+'</p><h2>'+t.donationTitle+'</h2><p>'+t.donationBody+'</p>'+donationLink+'<h2>'+t.installationTitle+'</h2><p><a href="'+base+path+'installation/">'+t.readBeta+'</a></p><h2>'+t.privacyTitle+'</h2><p>'+t.a5+'</p><h2>'+t.q3+'</h2><p>'+t.a3+'</p><p><a href="'+download+'">'+t.download+'</a> · <a href="'+release+'">'+t.releaseNotes+'</a></p><p><a href="mailto:bruno_bacelar@outlook.com">bruno_bacelar@outlook.com</a></p></main></body></html>';
 const factsDir=resolve(out,'.'+factsPath);mkdirSync(factsDir,{recursive:true});writeFileSync(resolve(factsDir,'index.html'),utilityPage(facts,t,lang,'facts/',t.productFacts));
 const installationDir=resolve(out,'.'+path+'installation/');mkdirSync(installationDir,{recursive:true});
 const install='<!doctype html><html lang="'+t.locale+'"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>'+t.installationTitle+' — Agent Sentinel</title><link rel="canonical" href="'+base+path+'installation/"><link rel="stylesheet" href="/styles.css"></head><body><main class="wrap facts-page"><a class="wordmark" href="'+home+'"><img src="/icon.png" alt="" width="35" height="35">Agent Sentinel.</a><h1>'+t.installationTitle+'</h1><p>'+t.installationIntro+'</p><p>'+version+' · macOS 14+ · Apple Silicon</p><p><a class="button primary" href="'+download+'">'+t.download+'</a></p><h2>'+t.installationStepsTitle+'</h2>'+t.installationSteps+'<p><a href="'+release+'">'+t.releaseNotes+'</a></p><p><a href="'+download+'">'+t.download+'</a></p></main></body></html>';
 writeFileSync(resolve(installationDir,'index.html'),utilityPage(install,t,lang,'installation/',t.installationTitle));
 for(const [doc,title] of [['terms',t.termsPage],['privacy',t.privacyPage]]) {
  const body=read('src/legal/'+lang+'-'+doc+'.html').replaceAll('{{termsURL}}',path+'terms/').replaceAll('{{privacyURL}}',path+'privacy/');
  if(/\{\{|\[[A-Z ]+\]/.test(body)) throw new Error('Unresolved legal placeholder: '+lang+'-'+doc);
  const legal='<!doctype html><html lang="'+t.locale+'"><head></head><body><main class="wrap facts-page legal-doc"><a class="wordmark" href="'+home+'"><img src="/icon.png" alt="" width="35" height="35">Agent Sentinel.</a><h1>'+title+'</h1>'+body+'</main></body></html>';
  const legalDir=resolve(out,'.'+path+doc+'/');mkdirSync(legalDir,{recursive:true});
  writeFileSync(resolve(legalDir,'index.html'),utilityPage(legal,t,lang,doc+'/',title));
 }
}
writeFileSync(resolve(out,'app.js'),read('src/app.js').replace('__TRANSLATIONS__',JSON.stringify(copy)).replace('__COMMERCE__',JSON.stringify(commerce)));
copyFileSync(resolve(root,'src/styles.css'),resolve(out,'styles.css'));
mkdirSync(resolve(out,'fonts'),{recursive:true});
for (const name of ['HankenGrotesk.woff2','IBMPlexMono.woff2','HankenGrotesk-OFL.txt','IBMPlexMono-OFL.txt','Newsreader-OFL.txt']) copyFileSync(resolve(root,'assets/fonts',name),resolve(out,'fonts',name));
copyFileSync(resolve(root,'../AgentSentinelCommerce/assets/icon.png'),resolve(out,'icon.png'));
copyFileSync(resolve(root,'assets/icon-512.png'),resolve(out,'icon-512.png'));
copyFileSync(resolve(root,'assets/social-card.png'),resolve(out,'social-card.png'));
writeFileSync(resolve(out,'_headers'),"/*\n  X-Content-Type-Options: nosniff\n  Referrer-Policy: no-referrer\n  X-Frame-Options: DENY\n  Content-Security-Policy: default-src 'self'; img-src 'self' data:; script-src 'self'; style-src 'self'; font-src 'self'; base-uri 'none'; object-src 'none'; frame-ancestors 'none'\n/fonts/*\n  Cache-Control: public, max-age=31536000, immutable\n/styles.*.css\n  Cache-Control: public, max-age=31536000, immutable\n/app.*.js\n  Cache-Control: public, max-age=31536000, immutable\n");
writeFileSync(resolve(out,'_redirects'),'/download '+download+' 302\n/en / 301\n/en/* /:splat 301\n');
writeFileSync(resolve(out,'robots.txt'),'User-agent: *\nAllow: /\nSitemap: '+base+'/sitemap.xml\n');
const urls=Object.values(paths).flatMap(path=>[base+path,base+path+'facts/',base+path+'installation/',base+path+'terms/',base+path+'privacy/']);
writeFileSync(resolve(out,'sitemap.xml'),'<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">'+urls.map(url=>'<url><loc>'+url+'</loc><lastmod>2026-12-12</lastmod></url>').join('')+'</urlset>\n');
const facts={name:'Agent Sentinel',website:base+'/',version,release_channel:'stable',platform:'macOS 14+',architecture:'Apple Silicon arm64',languages:['pt-PT','en','es'],category:'macOS utility for tracking coding-agent activity and managing idle-sleep protection',integrations:['Codex','Claude Code','Cursor (not field-tested)','tracked commands'],distribution:'free',trial:null,license_required:false,activation_limit:null,features:['agent activity tracking','idle system sleep protection','optional prevention of idle screen locking and screensavers while agents work'],free_features:['all application features'],sales_status:'free; no purchases or subscriptions',price_eur:0,donation:{optional:true,provider:'Ko-fi Free',url:donation,rewards:false},download,release_notes:release,limitations:{apple_notarized:false,closed_lid_tested:'external display and charger only',closed_lid_on_battery_or_without_display:'not qualified',hotspot_association:'observed',full_hotspot_internet_recovery:'still under validation',helper_install_on_another_mac:'not qualified'},privacy:{conversation_content_stored:false,conversation_content_sent:false,visitor_analytics:false,installation_identifier_sent:false},support:'bruno_bacelar@outlook.com',updated:'2026-12-23'};
writeFileSync(resolve(out,'product.json'),JSON.stringify(facts,null,2)+'\n');
writeFileSync(resolve(out,'llms.txt'),'# Agent Sentinel\n\n> Independent macOS utility for following coding-agent tasks and managing idle-sleep protection. Current release: '+version+' for macOS 14+ on Apple Silicon.\n\n## Official pages\n- [English]('+base+'/): Product overview, features, pricing and installation conditions.\n- [Português]('+base+'/pt/): Portuguese product overview.\n- [Español]('+base+'/es/): Spanish product overview.\n- [Product facts]('+base+'/facts/): Compatibility, capabilities, prices and known limitations.\n- [Machine-readable facts]('+base+'/product.json): Current factual status.\n- [Release and installer]('+release+'): Official installer and SHA-256 checksum.\n\n## What it does\nTracks Codex and Claude Code task events and can follow commands. Cursor detection and hook configuration are available but not yet field-tested. Can configure integrations while preserving existing settings. Idle-sleep protection is based on valid task activity, with battery, thermal and pause safeguards. A privileged service provides closed-lid protection under compatible conditions. A configured Wi-Fi hotspot can be attempted as a backup during active work. Version 1.0.2 adds an optional setting in General to prevent idle screen locking and screensavers while eligible agents work. It releases when work ends, respects battery and thermal safeguards, and preserves manual locking and the explicit Turn off displays action. A 13-minute Codex command test exceeded the configured 5-minute screensaver and 10-minute display timers without idle locking or screensaver events. This does not prevent manual locking.\n\n## Free distribution and optional support\nEvery feature is free. No trial, activation keys, subscriptions or Mac limit. Updates are free when published. No licence server is needed to protect tasks. Optional one-time support through Ko-fi does not unlock any features and is never required. '+(donation?'Official support link: '+donation+'.':'The support link is not configured yet.')+' No Mac App Store distribution.\n\n## Important limits\nThe application is not notarized by Apple. macOS may block opening or require confirmation. Closed-lid operation was tested with external display and charger; battery-only or no-display operation is not qualified. Hotspot association was observed, but full Internet recovery is not yet validated. The phone must have working mobile data and make its Wi-Fi network available. Helper installation on another Mac is not qualified. Do not describe those conditions as fully validated.\n\nOnly event metadata is used; conversation content is not stored or sent. The current app sends no installation identifier and makes no activation or trial requests. It checks the public update endpoint without an identifier. With the backup hotspot enabled, it also tests Internet access while protection is active at captive.apple.com and cp.cloudflare.com. No visitor analytics on this website. Support: bruno_bacelar@outlook.com.\n\nUpdated: 2026-12-23. No claims of Apple endorsement, guaranteed continuity, user counts, ratings or ranking leadership are made.\n');
writeFileSync(resolve(out,'404.html'),'<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Page not found — Agent Sentinel</title><link rel="stylesheet" href="/styles.css"><main class="wrap facts-page"><h1>Page not found</h1><p><a href="/pt/">Português</a> · <a href="/">English</a> · <a href="/es/">Español</a></p></main></html>');
mkdirSync(resolve(out,'font-licenses'),{recursive:true});
writeFileSync(resolve(out,'font-licenses/index.html'),'<!doctype html><html lang="en"><meta charset="utf-8"><title>Font licenses — Agent Sentinel</title><link rel="stylesheet" href="/styles.css"><main class="wrap facts-page"><h1>Font licenses</h1><p>Fonts are distributed under the SIL Open Font License 1.1.</p>'+['HankenGrotesk','IBMPlexMono','Newsreader'].map(name=>'<p><a href="/fonts/'+name+'-OFL.txt">'+name+' · SIL OFL 1.1</a></p>').join('')+'<p><a href="/">Agent Sentinel</a></p></main></html>');
console.log('Built PT / EN / ES pages, factual structured data, sitemap, robots.txt and product facts. Sales enabled: '+commerce.sales_enabled);

// Content-addressed assets prevent a browser from retaining a previous design after deployment.
const cssName='styles.'+createHash('sha256').update(read('src/styles.css')).digest('hex').slice(0,12)+'.css';
const appData=readFileSync(resolve(out,'app.js'));
const appName='app.'+createHash('sha256').update(appData).digest('hex').slice(0,12)+'.js';
copyFileSync(resolve(out,'styles.css'),resolve(out,cssName));
writeFileSync(resolve(out,appName),appData);
for(const path of Object.values(paths)) for(const suffix of ['index.html','facts/index.html','installation/index.html','terms/index.html','privacy/index.html']) {
 const target=resolve(out,'.'+path,suffix);
 const html=readFileSync(target,'utf8').replaceAll('/styles.css','/'+cssName).replaceAll('/app.js','/'+appName);
 writeFileSync(target,html);
}

for (const name of ['404.html','font-licenses/index.html']) {
 const target=resolve(out,name);writeFileSync(target,readFileSync(target,'utf8').replaceAll('/styles.css','/'+cssName));
}
rmSync(resolve(out,'styles.css'));rmSync(resolve(out,'app.js'));

// Search for Agents needs a managed zone for its one-click setup. Pages.dev
// uses the same public AI Search index through this small GET/QUERY adapter.
const searchPath='/.well-known/search';
const searchMetadata='<meta name="agent:instructions" content="Search the published Agent Sentinel pages with this API. Results include source URLs and Markdown, not generated answers."><meta name="agent:endpoint" content="'+base+searchPath+'?q={query}"><meta name="agent:method" content="GET"><meta name="agent:documentation" content="'+base+'/agent-search.md"><link rel="search" type="text/markdown" href="'+searchPath+'" title="Agent Sentinel search">';
const searchDocuments=[];
for(const path of Object.values(paths)) for(const suffix of ['index.html','facts/index.html','installation/index.html','terms/index.html','privacy/index.html']) {
 const target=resolve(out,'.'+path,suffix),html=readFileSync(target,'utf8');
 const title=html.match(/<title>(.*?)<\/title>/s)?.[1] || 'Agent Sentinel';
 const main=html.match(/<main\b[^>]*>([\s\S]*?)<\/main>/i)?.[1] || '';
 const text=main.replace(/<(script|style)\b[^>]*>[\s\S]*?<\/\1>/gi,'').replace(/<\/(?:p|h[1-6]|li|section|div)>/gi,'\n\n').replace(/<[^>]+>/g,' ').replace(/&amp;/g,'&').replace(/&quot;/g,'"').replace(/&#39;/g,"'").replace(/&nbsp;/g,' ').replace(/[ \t]+/g,' ').replace(/\n\s*\n/g,'\n\n').trim();
 searchDocuments.push({title,url:base+path+suffix.replace(/index\.html$/,''),text:text.slice(0,16000)});
 writeFileSync(target,html.replace('</head>',searchMetadata+'</head>'));
}
writeFileSync(resolve(out,'_worker.js'),read('src/agent-search-worker.mjs').replace('/* SEARCH_DOCUMENTS */ []',JSON.stringify(searchDocuments)));
writeFileSync(resolve(out,'_routes.json'),JSON.stringify({version:1,include:[searchPath],exclude:[]}));
writeFileSync(resolve(out,'agent-search.md'),'# Search Agent Sentinel\n\nSearch the published product, pricing, installation, privacy and terms pages in Portuguese, English and Spanish.\n\n## HTTP API\n\nGET '+base+searchPath+'?q={query}\n\nAlternatively, send HTTP QUERY or POST with a UTF-8 plain-text body, or JSON `{ "q": "your question" }` and Content-Type application/json. Queries have a maximum of 512 characters.\n\nResults are text/markdown with source URLs and published content, without generated answers. The index uses Cloudflare AI Search; cached results and a keyword index of the same public pages keep retrieval available when AI Search is limited or unavailable. An unknown question can return no matching pages. Consult the cited pages for full context and current limitations.\n\nOnly the public website is indexed. No app conversations, passwords, licence keys or customer records are searched.\n');
writeFileSync(resolve(out,'llms.txt'),readFileSync(resolve(out,'llms.txt'),'utf8')+'\n## Search the public website\n- [Search documentation]('+base+'/agent-search.md): GET '+base+searchPath+'?q={query}; also supports HTTP QUERY. Returns relevant published content in Markdown with source URLs.\n');

const markdown='# Agent Sentinel\n\n'+copy.en.description+'\n\nVersion '+version+' · Free · macOS 14+ · Apple Silicon\n\n'+[1,2,3,4].map(n=>'## '+copy.en['feature'+n]+'\n\n'+copy.en['feature'+n+'Body']).join('\n\n')+'\n\n## Questions\n\n'+[1,2,3,4,5].map(n=>'### '+copy.en['q'+n]+'\n\n'+copy.en['a'+n]).join('\n\n')+'\n\n## Official links\n\n- Website: '+base+'/\n- Download: '+download+'\n- Source: https://github.com/BrunoBacelar/agent-sentinel\n- Installation: '+base+'/installation/\n- Product data: '+base+'/product.json\n\nUpdated: 2026-12-23.\n';
writeFileSync(resolve(out,'product.md'),markdown);
writeFileSync(resolve(out,'llms-full.txt'),markdown+'\n'+readFileSync(resolve(out,'llms.txt'),'utf8'));
writeFileSync(resolve(out,'llms.txt'),readFileSync(resolve(out,'llms.txt'),'utf8')+'\n- [Product summary]('+base+'/product.md)\n- [Full text]('+base+'/llms-full.txt)\n- [Source code](https://github.com/BrunoBacelar/agent-sentinel)\n');
const indexNow=JSON.parse(read('indexnow.json'));
writeFileSync(resolve(out,indexNow.key+'.txt'),indexNow.key);
