import json
from shapely import wkt
from shapely.geometry import Polygon,LineString
from shapely.ops import unary_union
p=json.load(open('/audit/project.json'))
n=json.load(open('/audit/native-reference.coppercam'))
results=[]
for i in [0,1]:
 a=[wkt.loads(c['__inst__']) for c in p['objs'][i]['solid_geometry']]
 b=[Polygon([(q['x'],q['y']) for q in c['points']]) for c in n['layers'][i]['contours']]
 if i==0:
  # Native contours retain negative winding for inner rings.
  solids=[g for g,c in zip(b,n['layers'][i]['contours']) if g.exterior.is_ccw]
  holes=[g for g,c in zip(b,n['layers'][i]['contours']) if not g.exterior.is_ccw]
  aa=unary_union(a);bb=unary_union([g.difference(unary_union([h for h in holes if g.contains(h)])) for g in solids])
 else:
  aa=unary_union([g.boundary if g.geom_type=='Polygon' else g for g in a]);bb=unary_union([g.boundary for g in b])
 item={'name':['Gerber artwork','Isolation 2 passes'][i],'flatcam_bounds':aa.bounds,'native_bounds':bb.bounds,'hausdorff_mm':aa.hausdorff_distance(bb),'flatcam_length_mm':aa.length,'native_length_mm':bb.length,'flatcam_area_mm2':aa.area,'native_area_mm2':bb.area}
 item['within_0_02_mm']=item['hausdorff_mm']<0.02
 if i==1:
  last=unary_union([g.boundary for g in b[4:]])
  item['last_pass_hausdorff_mm']=aa.hausdorff_distance(last)
  item['last_pass_within_0_02_mm']=item['last_pass_hausdorff_mm']<0.02
  item['finding']='FlatCAM GerberObject.py:619,622 assigns instead of accumulating combined passes; reference contains final pass only. Native retains both passes.'
 results.append(item)
print(json.dumps(results,indent=2))
open('/audit/comparison.json','w').write(json.dumps(results,indent=2))
