"""Build the bundled ECU/DTC index from a local diag.zip. No HTML execution."""
from collections import defaultdict, Counter
import gzip
import html
import json
from pathlib import Path
import re
import sys
import zipfile

with zipfile.ZipFile(sys.argv[1]) as archive:
    source = archive.read("ZE1_diagnostic_parameters.html").decode("utf-8-sig")
    dtc = archive.read("ZE1_DTC_all_ECU_RU.md").decode("utf-8-sig")
book = json.loads(source.split('id="book">')[1].split('</script>')[0])
families = book["families"]
profiles = {}
routes = set()
modules = []
names = {}
labels = {
    'HCM':'VCM','Lithium_Battery_Control':'LBC','LBC':'LBC 2',
    'TBD_OBC':'PDM','Motoro_Control_Unit':'Инвертор','SBW':'Селектор',
    'TBDAVM':'AVM','ADAS_sub':'ADAS 2','TBDADAS_ICC':'ADAS','IPDM_ER':'IPDM',
    'AIRBAG':'SRS','Digital_Sound_Controller':'VSP','SIDE_RADAR_LEFT':'Радар слева',
    'SIDE_RADAR_RIGHT':'Радар справа','LDW':'Камера','HVAC':'Климат','METER':'Приборы',
    'MULTI_AV':'Мультимедиа','SONAR':'Сонар','LASER':'Дальномер','TBDA_IVCRenault_common':'IVC',
    'CHASSIS_CONTROL':'Шасси','CAN_GATEWAY2':'Шлюз 6CH','ENERGY_FLOW':'Ручник',
    'EACT':'Тормоза','Wireless_Charger_Smartphone':'Зарядка Qi','TBDESS_CONTROLLER':'ESS',
    'AIR_PRESSURE_MONITOR':'TPMS','ENGINE':'Двигатель',
    'TBDSide_Obstacle_Warning_Front_Left':'Передний левый',
    'TBDSide_Obstacle_Warning_Front_Right':'Передний правый',
    'ACCELE_PEDAL_ACT':'Педаль','INTELLIGENT_KEY':'Ключ','Gateway':'Шлюз',
    'CAN_GATEWAY3':'Шлюз 3','TBDSecurity_Gateway_Gen3':'Шлюз Gen3','E_SUS':'Подвеска',
}
for f in families:
    fid = f['id']
    names[f['name']] = fid
    pp = []
    for p in f['profiles']:
        key = p['id']
        assert key not in profiles
        profiles[key] = fid
        buses = re.findall(r'0x([A-F0-9]+) → 0x([A-F0-9]+)',p['can'])
        assert buses
        routes.update(buses)
        cmds = {i['request'].replace(' ','') for i in f['params']
                if key in i['profiles'] and i['category'].startswith('Идентификация')}
        probe = next((i for i in ('2183','22F187','22F191','22F194','22F188','22F18A','22F18C','21F0')
                      if i in cmds),None)
        pp.append([key,p['detected'],html.unescape(p['ecu']),buses,probe])
    modules.append([fid,labels.get(fid,fid),f['name'].replace(' · ',', '),pp])

assert (len(modules),len(profiles),len(routes)) == (41,146,44)
by_esm = {}
by_family = defaultdict(list)
count = Counter()
esm = None
def tidy(s):
    return html.unescape(s.strip(chr(96)).replace('\\|','|').replace('<br>',' ').replace(' — ', ', ').replace(' · ', ', ')).strip()
for line in dtc.split('## Поиск по коду')[0].splitlines():
    heading = re.fullmatch(r'<a id="esm-(\d+)"></a>',line)
    if heading:
        esm = heading[1]
    if not line.startswith('| '): continue
    cols = [i.strip() for i in line.strip('|').split(' | ')]
    link = re.search(r'\[ESM\]\(#esm-(\d+)\)',line)
    if link:
        name = html.unescape(cols[0].split('](')[0][1:])
        by_esm[link[1]] = names[name]
    codes = re.findall(chr(96)+r'([PCBU][0-9A-F]{4}(?:-[0-9A-F]{2})?)'+chr(96), cols[0].split('<br>')[0])
    if not codes: continue
    caption = tidy(cols[1])
    en = tidy(cols[2])
    status = '_STATUSOFDTC#' in cols[0]
    if status:
        assert '_STATUSOFDTC#0== 0x01' in cols[0] and '_STATUSOFDTC#3== 0x01' in cols[0]
    condition = ''
    if len(cols)==6:
        fids = [cols[2]]
        en = ''
        fid = profiles[fids[0]]
        src = 'EvUtil'
    elif esm:
        fids = []
        fid = by_esm[esm]
        src = 'ESM'
        if esm in ('3','4'): src += ' 40 кВт·ч'
        if esm=='5': src += ' 6 кВт'
        if len(cols)==5 and cols[3]!='—': condition=tidy(cols[3])
    else:
        assert len(cols)==5
        raw = [re.fullmatch(r'(\d+)(?: ×(\d+))?',n) for n in cols[4].split(', ')]
        fids = [m[1] for m in raw]
        fid, = {profiles[k] for k in fids}
        count['records'] += sum(int(m[2] or 1) for m in raw)
        src = 'CONSULT'
        condition = tidy(cols[3])
        if '²' in cols[0]:
            src += ' (метка и код расходятся)'
    count[src.split()[0]]+=1
    for code in codes:
        by_family[fid].append([code,caption,en,condition,src,fids,status])
assert len(by_family)==41 and len(by_esm)==27
assert count['records']==25592 and count['ESM']==1451 and count['EvUtil']==4, count
payload = json.dumps([modules,by_family],ensure_ascii=False,separators=(',',':')).encode()
assert b':/' not in payload and b'<script' not in payload
out = Path(__file__).resolve().parents[1]/'assets/ecu_catalogue.json.gz'
out.write_bytes(gzip.compress(payload,compresslevel=9,mtime=0))
print(count, 'routes',len(routes),'catalogue bytes',out.stat().st_size)

