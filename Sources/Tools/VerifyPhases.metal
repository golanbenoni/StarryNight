// Test-only entry points. This library is never copied into either product.
#include "../Shared/NightScene.metal"

fragment float4 verifyCityRoomStates(NightVertexOut in [[stage_in]],
                                     constant NightUniforms &u [[buffer(0)]]) {
    float2 room = floor(in.position.xy);
    return float4(mcRoomLightState(room, 37.1, u.time, true),
                  mcRoomLightState(room, 83.6, u.time, false),
                  mcExteriorLight(mcTimeOfDay(u.time), 23.1), 1.0);
}

// All inspection cameras share one scale: a 4.8-world-unit square, compared
// with the model's 3-unit saucer beam. Never fit individual views to their
// silhouettes: doing so would conceal proportion changes between projections.
// View 0 dorsal, 1 ventral, 2 port side, 3 front. Bow is -z, dorsal is +y.
static void verifyShipInspectionRay(NightVertexOut in, constant NightUniforms &u,
                                    uint view, thread float3 &origin,
                                    thread float3 &direction) {
    float pixelsPerUnit = min(u.resolution.x, u.resolution.y) / 4.8;
    float2 screen = (in.position.xy - u.resolution * 0.5) / max(pixelsPerUnit, 1.0);
    if (view == 2u) {
        // Port side: bow at image-left, dorsal at image-top.
        origin = float3(-5.0, -screen.y - 0.1, screen.x + 0.2);
        direction = float3(1.0, 0.0, 0.0);
    } else if (view == 3u) {
        // Looking aft from the bow: screen-right is world -x.
        origin = float3(-screen.x, -screen.y - 0.1, -5.0);
        direction = float3(0.0, 0.0, 1.0);
    } else {
        bool ventral = view == 1u;
        origin = float3(screen.x * (ventral ? -1.0 : 1.0),
                        ventral ? -5.0 : 5.0, screen.y + 0.2);
        direction = float3(0.0, ventral ? 1.0 : -1.0, 0.0);
    }
}

static float4 verifyShipOrthographic(NightVertexOut in, constant NightUniforms &u,
                                     uint view, texture2d<float> registryAtlas,
                                     sampler registrySampler) {
    float3 origin, direction;
    verifyShipInspectionRay(in, u, view, origin, direction);
    SSIntersection hit = ssTrace(origin, direction);
    float3 color = 0.0;
    if (hit.distance < 100.0) color = ssSurface(hit, direction, u.time, registryAtlas, registrySampler);
    // Match the main fragment's exposure, lens falloff, and highlight rolloff.
    float2 p = float2((in.position.x - u.resolution.x * 0.5) / max(u.resolution.y, 1.0),
                      1.0 - in.position.y / max(u.resolution.y, 1.0));
    float aspect = u.resolution.x / max(u.resolution.y, 1.0);
    float2 v = float2(p.x / max(aspect, 0.01), p.y - 0.51);
    color *= 1.0 - 0.28 * dot(v, v);
    color *= max(u.exposure, 0.15);
    color = color / (1.0 + color * 0.22);
    return float4(max(color, 0.0), 1.0);
}

fragment float4 verifyShipDorsal(NightVertexOut in [[stage_in]],
                                constant NightUniforms &u [[buffer(0)]],
                                texture2d<float> registryAtlas [[texture(0)]],
                                sampler registrySampler [[sampler(0)]]) {
    return verifyShipOrthographic(in, u, 0u, registryAtlas, registrySampler);
}

fragment float4 verifyShipVentral(NightVertexOut in [[stage_in]],
                                 constant NightUniforms &u [[buffer(0)]],
                                 texture2d<float> registryAtlas [[texture(0)]],
                                 sampler registrySampler [[sampler(0)]]) {
    return verifyShipOrthographic(in, u, 1u, registryAtlas, registrySampler);
}

fragment float4 verifyShipSide(NightVertexOut in [[stage_in]],
                               constant NightUniforms &u [[buffer(0)]],
                               texture2d<float> registryAtlas [[texture(0)]],
                               sampler registrySampler [[sampler(0)]]) {
    return verifyShipOrthographic(in, u, 2u, registryAtlas, registrySampler);
}

fragment float4 verifyShipFront(NightVertexOut in [[stage_in]],
                                constant NightUniforms &u [[buffer(0)]],
                                texture2d<float> registryAtlas [[texture(0)]],
                                sampler registrySampler [[sampler(0)]]) {
    return verifyShipOrthographic(in, u, 3u, registryAtlas, registrySampler);
}

// Unlit categorical masks expose actual ssTrace geometry, independent of dark
// paint, windows, atlas glyphs, and scene lighting. Exact RGB bits identify the
// visible component; black is a miss. reserved0 selects the inspection camera.
fragment float4 verifyShipGeometry(NightVertexOut in [[stage_in]],
                                   constant NightUniforms &u [[buffer(0)]]) {
    uint view = uint(clamp(u.reserved0, 0.0, 3.0));
    float3 origin, direction;
    verifyShipInspectionRay(in, u, view, origin, direction);
    SSIntersection hit = ssTrace(origin, direction);
    if (hit.distance >= 100.0) return float4(0.0, 0.0, 0.0, 1.0);
    uint material = hit.material;
    uint group = material <= 2u || material == 9u ? 1u
               : material == 3u || material == 10u || material == 11u ? 2u
               : material == 6u || material == 7u ? 3u
               : material == 5u ? 4u : material == 8u ? 5u
               : material == 12u ? 6u : 7u;
    return float4(float(group & 1u), float((group >> 1u) & 1u),
                  float((group >> 2u) & 1u), 1.0);
}

fragment float4 verifyPonySignMotion(NightVertexOut in [[stage_in]],
                                    constant NightUniforms &u [[buffer(0)]]) {
    float angle = ppSignAngle(u.time);
    return float4(angle > 0.005 ? 1.0 : 0.0, angle < -0.005 ? 1.0 : 0.0,
                  abs(angle) > 0.005 ? 1.0 : 0.0, 1.0);
}

fragment float4 verifyPonySignFace(NightVertexOut in [[stage_in]],
                                  constant NightUniforms &u [[buffer(0)]],
                                  texture2d<float> ponySignAtlas [[texture(1)]],
                                  sampler registrySampler [[sampler(0)]]) {
    float2 uv = in.position.xy / max(u.resolution, float2(1.0));
    return float4(max(ppSignFace(uv, u.time, ponySignAtlas, registrySampler), 0.0), 1.0);
}

fragment float4 verifyPonyRain(NightVertexOut in [[stage_in]],
                              constant NightUniforms &u [[buffer(0)]]) {
    float2 p = float2((in.position.x - u.resolution.x * 0.5) / max(u.resolution.y, 1.0),
                      1.0 - in.position.y / max(u.resolution.y, 1.0));
    float aspect = u.resolution.x / max(u.resolution.y, 1.0);
    float3 rain = ppRainVolume(ppCameraOrigin(u.time), ppCameraRay(p, aspect, u.time),
                              max(u.reserved0, 0.0), u.time, u.starDensity);
    return float4(max(rain, 0.0), 1.0);
}

// Exact float observations of the product path. This stays in the diagnostic
// library: no encoded color quantization and no copied CPU camera spline.
// Samples span one complete six-minute circuit at quarter-second intervals.
kernel void verifyPonyCameraSamples(device float4 *samples [[buffer(0)]],
                                   uint sample [[thread_position_in_grid]]) {
    if (sample > 1440u) return;
    float t = float(sample) * 0.25;
    PPCameraPose camera = ppCameraPose(t);
    float3 forward = normalize(camera.target - camera.origin);
    float3 right = normalize(cross(forward, float3(0,1,0)));
    float3 up = cross(right, forward);
    float nearest = 1000., crossing = 1000.;
    for (int x=-1;x<=1;++x) for (int y=-1;y<=1;++y) for (int z=-1;z<=1;++z) {
        if (x==0 && y==0 && z==0) continue;
        float3 direction = normalize(float3(x,y,z));
        PPIntersection h = ppTrace(camera.origin, direction);
        if (h.distance > 0.) nearest = min(nearest,h.distance);
        // A small segment centred on the eye detects crossing nearby thin
        // walls, roof planes, props or terrain, in addition to outward rays.
        h = ppTrace(camera.origin - direction*.5, direction);
        if (h.distance > 0. && h.distance < 1.) crossing = min(crossing,abs(h.distance-.5));
    }
    float cottageDistance = 1000.;
    for (uint house=0;house<14u;++house) {
        float3 lo,hi;float ridge;bool alongZ;
        ppStreetBuilding(house,lo,hi,ridge,alongZ);
        lo -= float3(.25,.05,.30); hi = float3(hi.x+.25,ridge+.14,hi.z+.25);
        float3 q = max(lo-camera.origin,camera.origin-hi);
        float d = length(max(q,0.)) + min(max(q.x,max(q.y,q.z)),0.);
        cottageDistance = min(cottageDistance,d);
    }
    for(uint house=0;house<ppTownBuildingCount();++house) {
        PPTownBuilding b=ppTownBuilding(house);
        float3 local=ppTownToLocal(camera.origin,b);
        float3 lo=float3(-b.halfSize.x-.42,-1.4,-b.halfSize.y-.42);
        float3 hi=float3(b.halfSize.x+.42,b.ridge+.85,b.halfSize.y+.42);
        float3 q=max(lo-local,local-hi);
        cottageDistance=min(cottageDistance,length(max(q,0.))+min(max(q.x,max(q.y,q.z)),0.));
    }
    PPIntersection ground = ppTrace(camera.origin,float3(0,-1,0));
    // Conservative volumes also reject an eye starting inside an inn solid;
    // ppBox's nearest-entry intersection intentionally ignores interior eyes.
    float innDistance=1000.;
    for (uint part=0;part<3u;++part) {
        float3 lo=part==0u?float3(-4.3,0,2.1):part==1u?float3(-5.5,0,-.3):float3(3.8,0,3.2);
        float3 hi=part==0u?float3(4.3,5.8,6.6):part==1u?float3(-3.4,4.4,5.9):float3(5.35,2.95,6.25);
        float3 q=max(lo-camera.origin,camera.origin-hi);
        innDistance=min(innDistance,length(max(q,0.))+min(max(q.x,max(q.y,q.z)),0.));
    }
    float4 anchors;
    for(uint anchor=0;anchor<2u;++anchor) {
        // Fixed world locations: the lit bay window and sign hanging point.
        float3 world=anchor==0u?float3(1.29,2.27,2.30):float3(2.49,3.26,1.57);
        float3 v=world-camera.origin;
        float d=dot(v,forward),focal=1.26*camera.framing;
        float2 uv=float2(.5-dot(v,right)*focal/(d*1.7777778),.51-dot(v,up)*focal/d);
        if(d<=.01)uv=float2(-100.);
        if(anchor==0u)anchors.xy=uv;else anchors.zw=uv;
    }
    samples[sample*8u] = float4(camera.origin,camera.framing);
    samples[sample*8u+1u] = float4(camera.target,nearest);
    samples[sample*8u+2u] = float4(forward,crossing);
    samples[sample*8u+3u] = float4(right,cottageDistance);
    samples[sample*8u+4u] = float4(up,ground.distance);
    samples[sample*8u+5u] = float4(ppCameraRay(float2(0,.49),1.7777778,t),innDistance);
    samples[sample*8u+6u] = anchors;
    float innRays=0.,neighborRays=0.,architectureRays=0.;
    for(int y=0;y<5;++y)for(int x=0;x<9;++x) {
        float2 p=float2((float(x)/8.-.5)*1.7777778,.1+float(y)*.2);
        PPIntersection h=ppTrace(camera.origin,ppCameraRay(p,1.7777778,t));
        if(h.distance<150. && h.material!=3u)architectureRays+=1.;
        if(h.distance<150. && (h.material==1u||h.material==2u))innRays+=1.;
        if(h.distance<150. && ((h.material>=20u&&h.material<34u)||(h.material>=40u&&h.material<54u)
             ||(h.material>=60u&&h.material<74u)||(h.material>=90u&&h.material<104u)))neighborRays+=1.;
    }
    float seamVelocityGap=0.;
    if(sample==0u) {
        float3 before=(ppCameraPose(360.).origin-ppCameraPose(359.9).origin)*10.;
        float3 after=(ppCameraPose(.1).origin-ppCameraPose(0.).origin)*10.;
        seamVelocityGap=length(after-before);
    }
    samples[sample*8u+7u]=float4(innRays,neighborRays,architectureRays,seamVelocityGap);
}

fragment float4 verifyPonyStreetClosure(NightVertexOut in [[stage_in]],
                                       constant NightUniforms &u [[buffer(0)]]) {
    uint house = min(uint(in.position.x), 13u), face = min(uint(in.position.y), 6u);
    float3 lo, hi; float ridge; bool alongZ;
    ppStreetBuilding(house, lo, hi, ridge, alongZ);
    float3 center = (lo + hi) * 0.5, origin = center, direction = float3(0.0);
    if (face == 0u) { origin.z = lo.z - 2.0; direction.z = 1.0; }
    else if (face == 1u) { origin.z = hi.z + 2.0; direction.z = -1.0; }
    else if (face == 2u) { origin.x = lo.x - 2.0; direction.x = 1.0; }
    else if (face == 3u) { origin.x = hi.x + 2.0; direction.x = -1.0; }
    else if (face < 6u) {
        origin.y = mix(hi.y, ridge, 0.5);
        if (alongZ) {
            origin.x = mix(lo.x, hi.x, 0.47);
            origin.z = face == 4u ? lo.z - 2.0 : hi.z + 2.0;
            direction.z = face == 4u ? 1.0 : -1.0;
        } else {
            origin.z = mix(lo.z, hi.z, 0.49);
            origin.x = face == 4u ? lo.x - 2.0 : hi.x + 2.0;
            direction.x = face == 4u ? 1.0 : -1.0;
        }
    } else {
        origin = float3(mix(lo.x, hi.x, 0.27), ridge + 2.0, mix(lo.z, hi.z, 0.34));
        direction.y = -1.0;
    }
    PPIntersection hit = {1000.0, float3(0.0), float3(0.0), 0u};
    ppStreetHouse(origin, direction, house, hit);
    bool found = hit.distance > 0.0 && hit.distance < 1000.0;
    bool valid = found && isfinite(hit.distance) && all(isfinite(hit.point))
              && all(isfinite(hit.normal)) && abs(length(hit.normal) - 1.0) < 0.01;
    return float4(found ? 1.0 : 0.0, valid ? 1.0 : 0.0, 0.0, 1.0);
}

fragment float4 verifyPonyStreetGrounding(NightVertexOut in [[stage_in]],
                                         constant NightUniforms &u [[buffer(0)]]) {
    uint house=min(uint(in.position.x),13u),corner=min(uint(in.position.y),3u);
    float3 lo,hi;float ridge;bool alongZ;
    ppStreetBuilding(house,lo,hi,ridge,alongZ);
    float x=(corner%2u==0u)?lo.x+.04:hi.x-.04;
    bool back=corner>=2u;
    float z=back?hi.z:lo.z;
    float3 origin=float3(x,ppTownGroundHeight(float2(x,z))+.025,z+(back?2.:-2.));
    float3 direction=float3(0,0,back?-1.:1.);
    PPIntersection hit={1000.,float3(0),float3(0),0};
    ppStreetHouse(origin,direction,house,hit);
    bool grounded=hit.distance>.001&&hit.distance<2.2;
    bool valid=grounded&&all(isfinite(hit.point))&&all(isfinite(hit.normal))&&abs(length(hit.normal)-1.)<.01;
    return float4(grounded?1.:0.,valid?1.:0.,0,1);
}

kernel void verifyPonyTownMetadata(device float4 *samples [[buffer(0)]],
                                  uint index [[thread_position_in_grid]]) {
    if(index!=0u)return;
    uint count=ppTownBuildingCount();
    samples[0]=float4(float(count),0,0,1);
    for(uint house=0;house<count;++house) {
        PPTownBuilding b=ppTownBuilding(house);
        float foundationMargin=1000.;
        for(int z=-1;z<=1;z+=2)for(int x=-1;x<=1;x+=2) {
            float3 corner=ppTownToWorld(float3(float(x)*(b.halfSize.x+.04),0,float(z)*(b.halfSize.y+.04)),b);
            foundationMargin=min(foundationMargin,ppTownGroundHeight(corner.xz)-(b.origin.y-1.35));
        }
        samples[1u+house*3u]=float4(b.origin,float(b.style));
        samples[2u+house*3u]=float4(b.halfSize,b.eave,b.ridge);
        samples[3u+house*3u]=float4(b.rotation,b.origin.y-ppTownGroundHeight(b.origin.xz),foundationMargin);
    }
}

static void verifyPonyTownProbeRay(uint house,uint face,thread float3 &worldOrigin,thread float3 &worldDirection) {
    PPTownBuilding b=ppTownBuilding(house);
    float w=b.halfSize.x,d=b.halfSize.y;
    bool ridgeAlongX=b.style==1u||b.style==4u;
    float jetty=b.style==0u?.16:(b.style==3u?.10:0.);
    float3 origin=float3(0,b.eave*.35,0),direction=float3(0);
    if(face==0u){origin.z=-d-2.;direction.z=1.;}
    else if(face==1u){origin.z=d+2.;direction.z=-1.;}
    else if(face==2u){origin.x=-w-2.;direction.x=1.;}
    else if(face==3u){origin.x=w+2.;direction.x=-1.;}
    else if(face<6u) {
        origin.y=mix(b.eave,b.ridge,.5);
        if(ridgeAlongX){origin.z=.12;origin.x=(face==4u?-1.:1.)*(w+2.);direction.x=face==4u?1.:-1.;}
        else {origin.x=-.065;origin.z=(face==4u?-1.:1.)*(d+2.);direction.z=face==4u?1.:-1.;}
    } else {
        origin=float3(-w*.45,b.ridge+2.,-d*.34);direction.y=-1.;
        if(face>6u) {
            float side=face==7u?-1.:1.;
            if(ridgeAlongX)origin=float3(-.3,b.ridge+2.,side*(d+.14+jetty));
            else origin=float3(side*(w+.12+jetty),b.ridge+2.,-.4);
        }
    }
    worldOrigin=ppTownToWorld(origin,b);worldDirection=ppTownDirectionToWorld(direction,b);
}

fragment float4 verifyPonyTownClosure(NightVertexOut in [[stage_in]],
                                     constant NightUniforms &u [[buffer(0)]]) {
    uint house=min(uint(in.position.x),ppTownBuildingCount()-1u),face=min(uint(in.position.y),8u);
    float3 origin,direction;verifyPonyTownProbeRay(house,face,origin,direction);
    PPIntersection hit={1000.,float3(0),float3(0),0};
    ppTownHouse(origin,direction,house,hit);
    bool found=hit.distance>0. && hit.distance<1000.;
    bool closed=found&&(face<6u?hit.distance<2.75:hit.material==2100u+house);
    bool valid=found&&isfinite(hit.distance)&&all(isfinite(hit.point))&&all(isfinite(hit.normal))
               &&abs(length(hit.normal)-1.)<.01;
    return float4(closed?1.:0.,valid?1.:0.,0,1);
}

fragment float4 verifyPonyTownCulling(NightVertexOut in [[stage_in]],
                                     constant NightUniforms &u [[buffer(0)]]) {
    uint house=min(uint(in.position.x),ppTownBuildingCount()-1u),face=min(uint(in.position.y),8u);
    float3 origin,direction;verifyPonyTownProbeRay(house,face,origin,direction);
    PPIntersection optimized={1000.,float3(0),float3(0),0},reference=optimized;
    ppTownTrace(origin,direction,optimized);
    for(uint i=0;i<ppTownBuildingCount();++i)ppTownHouse(origin,direction,i,reference);
    bool equal=abs(optimized.distance-reference.distance)<.003 && optimized.material==reference.material;
    bool valid=isfinite(optimized.distance)&&isfinite(reference.distance);
    return float4(equal?1.:0.,valid?1.:0.,0,1);
}

// Observe real geometry across the visible near-horizon belt. In v1.7, many
// of these rays escaped between the cottages onto an infinite, generic ground
// plane. Positive ground intersections alone cannot establish a complete town.
// Each camera is sampled at three world elevations across its horizontal FOV.
kernel void verifyPonyTownEnvironmentSamples(device float4 *samples [[buffer(0)]],
                                             constant float &aspect [[buffer(1)]],
                                             uint sample [[thread_position_in_grid]]) {
    const uint raysPerView = 37u * 5u;
    if(sample >= 73u*raysPerView) return;
    uint view = sample/raysPerView, ray = sample%raysPerView;
    uint x=ray%37u, elevation=ray/37u;
    PPCameraPose camera=ppCameraPose(float(view)*5.);
    float3 screenRay=ppCameraRay(float2((float(x)/36.-.5)*aspect,.49),aspect,camera);
    float3 heading=normalize(float3(screenRay.x,0,screenRay.z));
    const float elevations[5]={-.02,0.,.04,.08,.16};
    float3 direction=normalize(float3(heading.x,elevations[elevation],heading.z));
    PPIntersection hit=ppTrace(camera.origin,direction);
    samples[sample*2u]=float4(hit.distance,float(hit.material),direction.y,
                           all(isfinite(hit.point)) && all(isfinite(hit.normal)) && isfinite(hit.distance) ? 1. : 0.);
    samples[sample*2u+1u]=float4(hit.point.y,hit.normal.y,hit.point.x,hit.point.z);
}

// These probes call the product helpers with a static input. Scene animation
// cannot satisfy the display-care checks accidentally.
fragment float4 verifyDisplayCareGain(NightVertexOut in [[stage_in]],
                                      constant NightUniforms &u [[buffer(0)]]) {
    float gain = careGain(u.reserved0, uint(u.reserved1), u.reserved2 > 0.5);
    return float4(float3(gain), 1.0);
}

fragment float4 verifyDisplayCareCoordinates(NightVertexOut in [[stage_in]],
                                             constant NightUniforms &u [[buffer(0)]]) {
    float aspect = u.resolution.x / max(u.resolution.y, 1.0);
    float2 p = float2((in.position.x - u.resolution.x * 0.5) / max(u.resolution.y, 1.0),
                      1.0 - in.position.y / max(u.resolution.y, 1.0));
    p = careCoordinates(p, aspect, u.reserved0);
    return float4(0.5 + p.x / (aspect * 1.2), 0.1 + p.y * 0.8,
                  0.5 + 0.25 * sin(p.x * 32.0) * sin(p.y * 32.0), 1.0);
}

fragment float4 verifyDisplayCareOutput(NightVertexOut in [[stage_in]],
                                        constant NightUniforms &u [[buffer(0)]]) {
    return float4(careOutput(float3(3.0, 1.5, 0.75), u.reserved0, uint(u.reserved1), u.reserved2 > 0.5), 1.0);
}

fragment float4 verifyDisplayCareBounds(NightVertexOut in [[stage_in]],
                                        constant NightUniforms &u [[buffer(0)]]) {
    float aspect = u.resolution.x / max(u.resolution.y, 1.0), time = u.reserved0;
    float zoom = careZoom(time);
    float2 lower = float2(-aspect * 0.5, 0.0), upper = float2(aspect * 0.5, 1.0);
    bool covered = all(careCoordinates(lower, aspect, time) >= lower - 0.00001)
                && all(careCoordinates(upper, aspect, time) <= upper + 0.00001);
    bool boundedDrift = all(abs(careOffset(time, aspect)) <= float2(0.02601, 0.01401));
    return float4(zoom >= 1.0 && zoom <= 1.03501 ? 1.0 : 0.0,
                  covered ? 1.0 : 0.0, boundedDrift ? 1.0 : 0.0, 1.0);
}

// BTTF inspection calls the exact product geometry and material shader. Four
// parallel car projections share a fixed six-metre square, never auto-fitted.
// Front=-Z, above=+Y, side=-X in car-local coordinates; courthouse span=32 m.
static NarniaHit verifyBTTFModelHit(NightVertexOut in, constant NightUniforms &u,
                                    thread float3 &rd, thread bool &court) {
    uint view=uint(u.reserved0+.5);court=view==5u;
    float2 screen=(in.position.xy-u.resolution*.5)/u.resolution.y;
    float3 ro;
    if(court) {ro=float3(screen.x*32.,6.4-screen.y*32.,-12.);rd=float3(0,0,1);}
    else {
        screen*=6.;
        if(view==0u) {ro=float3(-screen.x,1.5-screen.y,-8.);rd=float3(0,0,1);}
        else if(view==1u) {ro=float3(screen.x,1.5-screen.y,8.);rd=float3(0,0,-1);}
        else if(view==2u) {ro=float3(-8.,1.5-screen.y,screen.x);rd=float3(1,0,0);}
        else if(view==3u) {ro=float3(screen.x,8.,screen.y);rd=float3(0,-1,0);}
        else {
            ro=float3(-4.,2.35,-6.);
            float3 forward=normalize(float3(0,.82,.1)-ro);
            float3 right=normalize(cross(forward,float3(0,1,0))),up=cross(right,forward);
            rd=normalize(forward*1.05+right*(screen.x/6.)-up*(screen.y/6.));
        }
        ro=btfCarWorldDirection(ro)+float3(btfCarX(22.),0,-.5);
        rd=btfCarWorldDirection(rd);
    }
    NarniaHit h={500.,float3(0),float3(0),0};
    if(court)btfCourthouse(ro,rd,h);else btfCar(ro,rd,btfCarX(22.),h);
    return h;
}

static uint verifyBTTFMaterialGroup(NarniaHit h,bool court) {
    uint m=h.material;
    if(court) {
        if(m==2u)return 1u;if(m==3u)return 2u;if(m==52u)return 3u;
        if(m==54u)return 4u;if(m==4u)return 5u;if(m==6u)return 6u;return 2u;
    }
    float3 p=btfCarLocalPoint(h.point,btfCarX(22.));
    if(m==43u||(m==70u&&p.y<.70))return 1u; // Stock panels/fascia, not film gear.
    if(m==41u)return 2u;if(m==42u)return 3u;
    // Polish is also used on the hook and machinery. Isolate wheel parts by
    // their real hit location instead of treating every polished item as a rim.
    for(uint axle=0;axle<2u;++axle) {
        float3 c=btfCarWheelCenter(axle);
        if(abs(p.x)>.70&&length(p.yz-c.yz)<btfCarWheelRadius(axle)+.005
           &&(m==40u||m==66u||m==67u||m==61u||m==47u))return 4u;
    }
    return 5u;
}

static float4 verifyBTTFModelColor(NightVertexOut in,constant NightUniforms &u,
                                   texture2d<float> materials,sampler smp,bool mask) {
    float3 rd;bool court;
    NarniaHit h=verifyBTTFModelHit(in,u,rd,court);
    if(h.material==0u)return float4(0,0,0,1);
    float3 color=btfSurface(h,rd,22.,22.,0.,materials,smp,1./u.resolution.y);
    bool valid=isfinite(h.distance)&&h.distance>.001&&all(isfinite(h.point))
        &&all(isfinite(h.normal))&&abs(length(h.normal)-1.)<.05&&all(isfinite(color));
    if(!valid)return float4(1,1,1,1); // Code 7: invalid geometry/material output.
    if(mask) {
        uint group=verifyBTTFMaterialGroup(h,court);
        return float4(float(group&1u),float((group>>1u)&1u),float((group>>2u)&1u),1);
    }
    color*=max(.15,u.exposure);
    return float4(max(color/(1.+color*.22),0.),1);
}

fragment float4 verifyBTTFModel(NightVertexOut in [[stage_in]],
                                constant NightUniforms &u [[buffer(0)]],
                                texture2d<float> materials [[texture(4)]],
                                sampler smp [[sampler(0)]]) {
    return verifyBTTFModelColor(in,u,materials,smp,false);
}
fragment float4 verifyBTTFModelMask(NightVertexOut in [[stage_in]],
                                    constant NightUniforms &u [[buffer(0)]],
                                    texture2d<float> materials [[texture(4)]],
                                    sampler smp [[sampler(0)]]) {
    return verifyBTTFModelColor(in,u,materials,smp,true);
}
