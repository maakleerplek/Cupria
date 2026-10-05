#include "CClipper.h"
#include "clipper2/clipper.h"
using namespace Clipper2Lib;
struct Store { PathsD paths; bool ok = true; };
static Store* s(CCPaths p) { return static_cast<Store*>(p); }
CCPaths cc_create(void) { return new Store(); }
void cc_free(CCPaths p) { delete s(p); }
void cc_add(CCPaths p, const CCPoint* points, int count) { PathD path; for(int i=0;i<count;i++) path.emplace_back(points[i].x,points[i].y); s(p)->paths.push_back(path); }
int cc_count(CCPaths p) { return (int)s(p)->paths.size(); }
int cc_size(CCPaths p,int i) { return (int)s(p)->paths.at(i).size(); }
CCPoint cc_point(CCPaths p,int i,int j) { auto q=s(p)->paths.at(i).at(j); return {q.x,q.y}; }
CCPaths cc_boolean(CCPaths subject,CCPaths clip,int operation) {
    auto out=new Store();
    try { out->paths=BooleanOp(static_cast<ClipType>(operation),FillRule::NonZero,s(subject)->paths,s(clip)->paths,5); }
    catch(...) { out->ok=false; } return out;
}
CCPaths cc_offset(CCPaths paths,double delta,int open) {
    auto out=new Store();
    try { out->paths=InflatePaths(s(paths)->paths,delta,JoinType::Round,open?EndType::Round:EndType::Polygon,2.0,5,0.005); }
    catch(...) { out->ok=false; } return out;
}
double cc_area(CCPaths p) { return Area(s(p)->paths); }
int cc_ok(CCPaths p) { return s(p)->ok?1:0; }
