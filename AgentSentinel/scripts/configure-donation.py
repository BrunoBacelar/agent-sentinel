#!/usr/bin/env python3
"""Configure a verified public Ko-fi profile consistently in app and website sources."""
import json,sys
from pathlib import Path
from urllib.parse import urlsplit
url=sys.argv[1] if len(sys.argv)==2 else ''
u=urlsplit(url)
if u.scheme!='https' or u.netloc!='ko-fi.com' or not u.path.strip('/') or u.query or u.fragment:
    raise SystemExit('Provide the verified public https://ko-fi.com/profile URL')
root=Path(__file__).resolve().parents[2]
for path,key in [('AgentSentinel/Assets/Commerce.json','donationURL'),('AgentSentinelCommerce/catalogue.json','donation_url')]:
    p=root/path
    data=json.loads(p.read_text());data[key]=url
    p.write_text(json.dumps(data,ensure_ascii=False,indent=2)+'\n')
print('Configured public donation URL in app and website sources. Rebuild before publishing.')
