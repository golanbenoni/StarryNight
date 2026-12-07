#!/usr/bin/env python3
"""Audit Bree's declared geometry using only the Python standard library.

Checks rotated building footprints against street centerlines, neighboring
buildings, renderer culling bounds, and the sampled cinematic camera envelope.
The audited formulas deliberately recognize the current shader layout: a changed
generator must update this reader instead of silently passing stale assumptions.
GPU intersection tests and visual review remain necessary.
"""
from __future__ import annotations

import argparse
import ast
import hashlib
import itertools
import json
import math
from pathlib import Path
import re
import sys


class LayoutError(ValueError):
    pass


def require(condition, message):
    if not condition:
        raise LayoutError(message)


def numbers(text):
    return tuple(float(x.strip()) for x in text.split(','))


def array(text, name, kind):
    match = re.search(r'\b' + name + r'\[\d+\]\s*=\s*\{(.*?)\};', text, re.S)
    require(match, f'Missing literal {name} array')
    return [numbers(x) for x in re.findall(kind + r'\(([^)]+)\)', match[1])]


def function(text, name, _next_name):
    """Extract a function without depending on neighboring comments/layout."""
    require(name in text, f'Missing {name}')
    start = text.index(name)+len(name)
    opening = text.index('{', start)
    depth = 0
    for index in range(opening,len(text)):
        if text[index] == '{': depth += 1
        elif text[index] == '}':
            depth -= 1
            if depth == 0: return text[start:index+1]
    raise LayoutError(f'Unclosed {name}')


def smooth(a, b, value):
    value = max(0.0, min(1.0, (value-a)/(b-a)))
    return value*value*(3-2*value)


def expression_value(node, z):
    """A small arithmetic reader; never executes source text as Python code."""
    if isinstance(node, ast.Constant) and isinstance(node.value, (int, float)):
        return node.value
    if isinstance(node, ast.Name) and node.id == 'z':
        return z
    if isinstance(node, ast.UnaryOp) and isinstance(node.op, (ast.USub, ast.UAdd)):
        value = expression_value(node.operand, z)
        return -value if isinstance(node.op, ast.USub) else value
    if isinstance(node, ast.BinOp):
        a, b = expression_value(node.left, z), expression_value(node.right, z)
        if isinstance(node.op, ast.Add): return a+b
        if isinstance(node.op, ast.Sub): return a-b
        if isinstance(node.op, ast.Mult): return a*b
        if isinstance(node.op, ast.Div): return a/b
    if (isinstance(node, ast.Call) and isinstance(node.func, ast.Name)
            and node.func.id == 'smoothstep' and len(node.args) == 3 and not node.keywords):
        return smooth(*(expression_value(x, z) for x in node.args))
    raise LayoutError('Unsupported main-road expression; update the audit reader')


def ground(z):
    if z < 8: return 0.0
    if z < 14: return (z-8)*.13
    if z < 24: return .78+(z-14)*.26
    if z < 39: return 3.38+(z-24)*.188
    if z < 62: return 6.20+(z-39)*.10
    return 8.50+min(z-62,100)*.035


def read_layout(source):
    compact = re.sub(r'\s+', '', source)
    for expected in ['floatseed=float((id*37u+17u)%101u)*.01,second=float((id*61u+31u)%103u)/102.;',
            'floateave=2.45+seed*1.65+(id%7u==0u?.72:0.);',
            'eave+1.35+second*.98,angles[orientation],id%5u,rotations[orientation]',
            'floatjetty=b.style==0u?.16:(b.style==3u?.10:0.);',
            'if(z<8.)return0.;if(z<14.)return(z-8.)*.13;',
            'if(z<24.)return.78+(z-14.)*.26;if(z<39.)return3.38+(z-24.)*.188;',
            'if(z<62.)return6.20+(z-39.)*.10;return8.50+min(z-62.,100.)*.035;']:
        require(expected in compact, 'Shader generator changed; update the audited formula reader')
    sites = array(source, 'ppTownSites', 'float4')
    rotations = array(source, 'rotations', 'float2')
    require(all(len(row) == 4 and all(math.isfinite(v) for v in row)
        and row[2] > 0 and row[3] > 0 for row in sites), 'Invalid town footprint')
    count = int(re.search(r'ppTownBuildingCount\(\)\s*\{\s*return\s+(\d+)u', source)[1])
    require(len(sites) == count and len(rotations) == 12, 'Town site or rotation count mismatch')
    require(all(abs(c*c+s*s-1) < .00001 for c, s in rotations), 'Invalid rotation basis')
    buildings = []
    for i, (x, z, w, d) in enumerate(sites):
        seed = ((i*37+17) % 101)*.01
        second = ((i*61+31) % 103)/102
        eave = 2.45+seed*1.65+(.72 if i % 7 == 0 else 0)
        jetty = .16 if i % 5 == 0 else .10 if i % 5 == 3 else 0
        buildings.append(dict(name=f'town-{i}', id=i, x=x, z=z, w=w, d=d,
            rotation=rotations[i % 12], base=ground(z), eave=eave,
            ridge=eave+1.35+second*.98, jetty=jetty, style=i % 5))
    old_function = function(source, 'static void ppStreetBuilding(', 'static float3 ppStreetLamp(')
    close = []
    for i, match in enumerate(re.finditer(r'(?:case \d+|default):lo=float3\(([^)]+)\);hi=float3\(([^)]+)\);ridge=([.\d]+);([^\n]*)', old_function)):
        lo, hi = numbers(match[1]), numbers(match[2])
        require(len(lo) == len(hi) == 3 and all(math.isfinite(v) for v in lo+hi)
            and all(a < b for a,b in zip(lo,hi)), 'Invalid close-cottage bounds')
        close.append(dict(name=f'close-{i}', id=i, x=(lo[0]+hi[0])/2, z=(lo[2]+hi[2])/2,
            w=(hi[0]-lo[0])/2, d=(hi[2]-lo[2])/2, rotation=(1.0, 0.0),
            base=lo[1], eave=hi[1]-lo[1], ridge=float(match[3])-lo[1], jetty=0.0,
            originalAlongZ='alongZ=false' not in match[4]))
    require(len(close) == 14, 'Expected all fourteen original close cottages')
    road_function = function(source, 'static float ppTownRoadDistance(', 'static void ppEllipsoid(')
    paths = {name: array(road_function, name, 'float2') for name in ['west', 'outer']}
    require(all(len(points) >= 2 and all(len(point) == 2 and all(math.isfinite(v) for v in point)
        for point in points) for points in paths.values()), 'Invalid road nodes')
    lane = function(source, 'static float ppLaneCenter(', '// The village is built')
    lane_expression = ' '.join(re.search(r'return\s+(.*?);', lane, re.S)[1].split())
    lane_ast = ast.parse(lane_expression, mode='eval').body
    paths['main'] = [(expression_value(lane_ast, z/10), z/10) for z in range(-450, 901)]
    house_function = function(source, 'static void ppTownHouse(', 'static void ppTownTrace(')
    local_bounds = re.search(r'float3\(-w-([.\d]+),(-?[.\d]+),-d-([.\d]+)\),float3\(w\+([.\d]+),b.ridge\+([.\d]+),d\+([.\d]+)\)', house_function)
    require(local_bounds, 'Unsupported house culling bounds')
    local_bounds = tuple(map(float, local_bounds.groups()))
    require('if(!ppVisibleBounds(o,r,' in re.sub(r'\s+', '', house_function)
        and ',h.distance))return;' in re.sub(r'\s+', '', house_function),
        'House bounds must use the current nearest intersection')
    bvh = read_bvh(source, len(buildings))
    return buildings, close, paths, bvh, local_bounds


def read_bvh(source, building_count):
    """Parse the literal stackless tree and prove its traversal/ID coverage.

    Escape indices are subtree ends, not arbitrary jumps. Validate the complete
    preorder topology so a malformed skip cannot silently omit a building.
    Floating point vector w fields encode exact small unsigned integers.
    """
    compact = re.sub(r'\s+', '', source)
    require('structPPTownTraceNode{float4lowAndEscape;float4highAndLeaf;};' in compact,
        'BVH node representation changed; update the audited reader')
    match = re.search(r'constant\s+PPTownTraceNode\s+ppTownTree\[(\d+)\]\s*=\s*\{(.*?)\};', source, re.S)
    require(match, 'Missing literal town BVH')
    pattern = r'\{\s*float4\(([^()]*)\)\s*,\s*float4\(([^()]*)\)\s*\}'
    entries = re.findall(pattern, match[2])
    require(re.fullmatch(r'[\s,]*', re.sub(pattern, '', match[2])), 'Unsupported town BVH literal')
    require(len(entries) == int(match[1]) and len(entries) > 0, 'BVH node count mismatch')
    nodes = []
    for index, (low, high) in enumerate(entries):
        lo, hi = numbers(low), numbers(high)
        require(len(lo) == len(hi) == 4 and all(math.isfinite(v) for v in lo+hi)
            and all(lo[axis] < hi[axis] for axis in range(3)), f'Invalid BVH bounds at node {index}')
        require(lo[3].is_integer() and index < lo[3] <= len(entries), f'Invalid BVH escape at node {index}')
        require(hi[3].is_integer() and 0 <= hi[3] <= 65535, f'Invalid BVH leaf encoding at node {index}')
        packed = int(hi[3])
        nodes.append(dict(low=lo[:3], high=hi[:3], escape=int(lo[3]), first=packed >> 2, count=packed & 3))
    ids_match = re.search(r'constant\s+uchar\s+ppTownLeafIDs\[(\d+)\]\s*=\s*\{(.*?)\};', source, re.S)
    require(ids_match, 'Missing literal town BVH building IDs')
    id_tokens = ids_match[2].strip().rstrip(',').split(',')
    require(all(re.fullmatch(r'\s*\d+\s*', token) for token in id_tokens), 'Unsupported BVH building-ID literal')
    ids = [int(token) for token in id_tokens]
    require(len(ids) == int(ids_match[1]) == building_count == 72 and sorted(ids) == list(range(building_count)),
        'Town BVH must contain all 72 original building IDs exactly once')
    trace = re.sub(r'\s+', '', function(source, 'static void ppTownTrace(', 'static float ppTownRoadDistance('))
    expected_trace = ('float3ro,float3rd,threadPPIntersection&h){uintnodeIndex=0u;while(nodeIndex<'
        + str(len(nodes)) + 'u){PPTownTraceNodenode=ppTownTree[nodeIndex];'
        'if(!ppVisibleBounds(ro,rd,node.lowAndEscape.xyz,node.highAndLeaf.xyz,h.distance)){'
        'nodeIndex=uint(node.lowAndEscape.w);continue;}'
        'uintleaf=uint(node.highAndLeaf.w),count=leaf&3u,first=leaf>>2u;'
        'for(uintj=0u;j<count;++j)ppTownHouse(ro,rd,uint(ppTownLeafIDs[first+j]),h);++nodeIndex;}}')
    require(trace == expected_trace, 'BVH traversal changed; update the audited reader')
    visible = re.sub(r'\s+', '', function(source, 'static bool ppVisibleBounds(', 'static void ppTownHouse('))
    require('float3inv=1./(rd+select(float3(-.0000001),float3(.0000001),rd>=0.));' in visible
        and 'float3a=(lo-ro)*inv,b=(hi-ro)*inv,n=min(a,b),f=max(a,b);' in visible
        and 'floatnear=max(n.x,max(n.y,n.z)),far=min(f.x,min(f.y,f.z));' in visible
        and 'returnfar>max(near,.001)&&near<limit;' in visible,
        'BVH must reject bounds behind the ray and beyond its nearest hit')
    visited, slots, leaves = set(), [], []

    def walk(index):
        require(index not in visited and 0 <= index < len(nodes), 'BVH reuses or leaves its node array')
        visited.add(index)
        node = nodes[index]
        if node['count']:
            require(node['escape'] == index+1, f'BVH leaf {index} skips another node')
            require(node['first']+node['count'] <= len(ids), f'BVH leaf {index} exceeds its building-ID array')
            slots.extend(range(node['first'], node['first']+node['count']))
            leaves.append(dict(node=index, buildings=ids[node['first']:node['first']+node['count']]))
        else:
            require(node['first'] == 0, f'BVH internal node {index} has an unsupported leaf encoding')
            left = index+1
            require(left < node['escape'], f'BVH node {index} has no children')
            right = nodes[left]['escape']
            require(left < right < node['escape'] and nodes[right]['escape'] == node['escape'],
                f'BVH child escape links do not enclose subtree {index}')
            for child in [left, right]:
                require(all(node['low'][axis] <= nodes[child]['low'][axis]
                    and node['high'][axis] >= nodes[child]['high'][axis] for axis in range(3)),
                    f'BVH parent {index} does not enclose child {child}')
                walk(child)
        return node['escape']

    require(walk(0) == len(nodes) and len(visited) == len(nodes), 'BVH root must reach every declared node')
    require(sorted(slots) == list(range(len(ids))), 'BVH leaves must reach every building-ID slot exactly once')
    return dict(nodes=nodes, leaves=leaves, buildingIDs=ids)


def local(building, point):
    c, s = building['rotation']
    x, z = point[0]-building['x'], point[1]-building['z']
    return c*x-s*z, s*x+c*z


def signed_distance(building, point, padding=0.0):
    x, z = local(building, point)
    qx, qz = abs(x)-building['w']-padding, abs(z)-building['d']-padding
    return math.hypot(max(qx, 0), max(qz, 0))+min(max(qx, qz), 0)


def vertices(building, padding_x=0.0, padding_z=0.0):
    c, s = building['rotation']
    return [(building['x']+c*x+s*z, building['z']-s*x+c*z)
        for x in [-building['w']-padding_x, building['w']+padding_x]
        for z in [-building['d']-padding_z, building['d']+padding_z]]


def intersection_depth(a, b, pad_a=0.0, pad_b=0.0):
    """Separating-axis test for two independently rotated rectangles."""
    va, vb = vertices(a, pad_a, pad_a), vertices(b, pad_b, pad_b)
    depth = math.inf
    for item in [a, b]:
        c, s = item['rotation']
        for axis in [(c, -s), (s, c)]:
            pa = [p[0]*axis[0]+p[1]*axis[1] for p in va]
            pb = [p[0]*axis[0]+p[1]*axis[1] for p in vb]
            overlap = min(max(pa), max(pb))-max(min(pa), min(pb))
            if overlap <= 0: return 0.0
            depth = min(depth, overlap)
    return depth


def dense_path(points, step):
    for start, end in zip(points, points[1:]):
        count = max(1, math.ceil(math.dist(start, end)/step))
        for sample in range(count+1):
            v = sample/count
            yield start[0]+(end[0]-start[0])*v, start[1]+(end[1]-start[1])*v


def roof_vertices(building):
    """World vertices of the actual closed gable roof, not its flat footprint."""
    town = building['name'].startswith('town-')
    w = building['w']+.18+building['jetty']
    d = building['d']+(.20 if town else .22)+building['jetty']
    e, r = building['eave'], building['ridge']
    points = [(-w,e,-d),(w,e,-d),(-w,e,d),(w,e,d)]
    if town:
        if building['style'] in [1,4]: points += [(-w,r,.12),(w,r,.12)]
        else: points += [(-.10,r,-d),(-.03,r-.06,d)]
    elif building['originalAlongZ']:
        peak = -.06*building['w']
        points += [(peak,r,-d),(peak+.035,r-.08,d)]
    else:
        peak = -.02*building['d']
        points += [(-w,r,peak),(w,r-.04,peak)]
    c, s = building['rotation']
    return [(building['x']+c*x+s*z,building['base']+y,building['z']-s*x+c*z)
        for x,y,z in points]


def subtract(a, b): return tuple(x-y for x,y in zip(a,b))
def cross(a,b): return (a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0])
def dot(a,b): return sum(x*y for x,y in zip(a,b))


def roof_envelope_depth(a, b):
    """3D separating axes for the six-vertex roof convex envelopes.

    All vertex-pair and vertex-triple axes include the required hull edge/face
    axes. A separated envelope proves that projected eave overlap is harmless.
    Slightly skewed roof quads remain conservatively enclosed by these hulls.
    """
    pa,pb = roof_vertices(a),roof_vertices(b)
    ea = [subtract(y,x) for x,y in itertools.combinations(pa,2)]
    eb = [subtract(y,x) for x,y in itertools.combinations(pb,2)]
    axes = [cross(subtract(y,x),subtract(z,x))
        for points in [pa,pb] for x,y,z in itertools.combinations(points,3)]
    axes += [cross(x,y) for x in ea for y in eb]
    depth = math.inf
    for axis in axes:
        length = math.sqrt(dot(axis,axis))
        if length < 1e-8: continue
        axis = tuple(x/length for x in axis)
        aa,bb = [dot(p,axis) for p in pa],[dot(p,axis) for p in pb]
        overlap = min(max(aa),max(bb))-max(min(aa),min(bb))
        if overlap <= 0: return 0.0
        depth = min(depth,overlap)
    return depth


def read_camera(source):
    camera = function(source, 'static PPCameraPose ppCameraStop(', 'static float3 ppCameraCurve(')
    stops = [numbers(x) for x in re.findall(r'return\s*\{\s*float3\(([^)]+)\)', camera)]
    require(len(stops) == 12, 'Expected twelve cinematic camera stops')
    require(all(len(point) == 3 and all(math.isfinite(v) for v in point) for point in stops), 'Invalid camera origin')
    curve = re.sub(r'\s+', '', function(source, 'static float3 ppCameraCurve(', 'static PPCameraPose ppCameraPose('))
    expected = 'return(2.*v3-3.*v2+1.)*b+(v3-2.*v2+v)*(c-a)*.325+(-2.*v3+3.*v2)*c+(v3-v2)*(d-b)*.325;'
    require(expected in curve, 'Camera interpolation changed; update the audited curve reader')
    require('fract(max(t,0.)/360.)*12.' in re.sub(r'\s+', '', source), 'Camera timing changed')
    return stops


def camera_point(stops, time):
    phase = (time/360 % 1)*12
    stop, v = int(phase), phase % 1
    a, b, c, d = (stops[i % 12] for i in [stop-1, stop, stop+1, stop+2])
    v2, v3 = v*v, v*v*v
    return tuple((2*v3-3*v2+1)*b[i]+(v3-2*v2+v)*(c[i]-a[i])*.325
        +(-2*v3+3*v2)*c[i]+(v3-v2)*(d[i]-b[i])*.325 for i in range(3))


def box_distance(point, lo, hi):
    q = [max(lo[i]-point[i], point[i]-hi[i]) for i in range(3)]
    return math.sqrt(sum(max(x, 0)**2 for x in q))+min(max(q), 0)


def audit(source, minimum_walk_width, step):
    buildings, close, paths, bvh, local_bounds = read_layout(source)
    all_buildings = buildings+close
    failures, roads = [], []
    tolerance = .001
    for name, points in paths.items():
        best = (math.inf, '', (0.0, 0.0))
        for point in dense_path(points, step):
            for item in all_buildings:
                distance = signed_distance(item, point, .04)
                if distance < best[0]: best = distance, item['name'], point
        record = dict(path=name, minimumFootprintClearanceMetres=best[0], nearestBuilding=best[1], point=best[2])
        roads.append(record)
        if best[0]+tolerance < minimum_walk_width/2:
            failures.append(dict(check='road walking corridor', **record))
    body_pairs, roof_pairs, roof_near_contacts, retained_joins = [], [], [], []
    attached = {(0,1), (1,2), (2,7), (3,4), (4,5), (11,13)}
    for i, a in enumerate(all_buildings):
        for b in all_buildings[i+1:]:
            body = intersection_depth(a, b)
            vertical = min(a['base']+a['eave'], b['base']+b['eave'])-max(a['base'], b['base'])
            roof = intersection_depth(a, b, .20+a['jetty'], .20+b['jetty'])
            joined = (a['name'].startswith('close-') and b['name'].startswith('close-')
                and (a['id'], b['id']) in attached and body <= .20 and roof <= .65)
            if joined:
                retained_joins.append(dict(a=a['name'], b=b['name'], bodyDepth=body, roofFootprintDepth=roof))
                continue
            if body > tolerance and vertical > tolerance:
                record = dict(a=a['name'], b=b['name'], penetrationMetres=body, verticalOverlapMetres=vertical)
                body_pairs.append(record); failures.append(dict(check='solid building intersection', **record))
            if roof > tolerance:
                envelope = roof_envelope_depth(a,b)
                record = dict(a=a['name'], b=b['name'], footprintOverlapMetres=roof,envelopePenetrationMetres=envelope)
                if envelope > tolerance:
                    roof_pairs.append(record); failures.append(dict(check='roof envelope intersection', **record))
                else:
                    roof_near_contacts.append(record)
    bounds_issues, required_leaves = [], []
    minimum_margin = math.inf
    minimum_envelope_margin = math.inf
    for leaf in bvh['leaves']:
        node = bvh['nodes'][leaf['node']]
        points = []
        for building_id in leaf['buildings']:
            item = buildings[building_id]
            extent = vertices(item, .18+item['jetty'], .20+item['jetty'])
            # Chimney cap corners are explicitly included even though current
            # roofs already enclose their horizontal extent.
            c, s = item['rotation']
            if item['id'] % 3 != 1:
                for dx in [-.23,.23]:
                    for dz in [-.26,.26]:
                        x, z = item['w']*.53+dx, item['d']*.35+dz
                        extent.append((item['x']+c*x+s*z, item['z']-s*x+c*z))
            top = item['base']+item['ridge']+(.78 if item['id'] % 3 != 1 else 0)
            for x, z in extent:
                for y in [item['base']-1.35, top]:
                    point = (x,y,z)
                    points.append(point)
                    margin = min(min(point[axis]-node['low'][axis],node['high'][axis]-point[axis]) for axis in range(3))
                    minimum_margin = min(minimum_margin, margin)
                    if margin < -tolerance:
                        bounds_issues.append(dict(building=item['name'],node=leaf['node'],point=point,marginMetres=margin))
            required_x, required_z = .18+item['jetty'], .20+item['jetty']
            mx, bottom, mz, hx, top_extra, hz = local_bounds
            if min(mx,hx)+tolerance < required_x or min(mz,hz)+tolerance < required_z or bottom > -1.35+tolerance or top_extra+tolerance < .78:
                bounds_issues.append(dict(building=item['name'], localCullBounds=list(local_bounds)))
            # Stronger than checking visible roof vertices: each leaf must
            # contain all eight world corners of the original local culling
            # envelope, including its foundation, jetty and chimney allowance.
            c,s = item['rotation']
            for x in [-item['w']-mx,item['w']+hx]:
                for z in [-item['d']-mz,item['d']+hz]:
                    for y in [bottom,item['ridge']+top_extra]:
                        point = (item['x']+c*x+s*z,item['base']+y,item['z']-s*x+c*z)
                        margin = min(min(point[axis]-node['low'][axis],node['high'][axis]-point[axis]) for axis in range(3))
                        minimum_envelope_margin = min(minimum_envelope_margin,margin)
                        if margin < -tolerance:
                            bounds_issues.append(dict(building=item['name'],node=leaf['node'],localEnvelopePoint=point,marginMetres=margin))
        required_leaves.append(dict(node=leaf['node'],buildingIDs=leaf['buildings'],
            low=[math.floor((min(point[axis] for point in points)-.5)*10)/10 for axis in range(3)],
            high=[math.ceil((max(point[axis] for point in points)+.5)*10)/10 for axis in range(3)]))
    failures.extend(dict(check='culling bounds', **item) for item in bounds_issues)
    stops = read_camera(source)
    camera_best = (math.inf, '', 0.0)
    camera_samples = 1441
    inn = [((-4.3,0,2.1),(4.3,5.8,6.6)),((-5.5,0,-.3),(-3.4,4.4,5.9)),((3.8,0,3.2),(5.35,2.95,6.25))]
    for index in range(camera_samples):
        time = index*.25; point = camera_point(stops, time)
        for item in all_buildings:
            x,z = local(item,(point[0],point[2]))
            padding = .42 if item['name'].startswith('town-') else .25
            bottom = -1.4 if item['name'].startswith('town-') else -.05
            extra = .85 if item['name'].startswith('town-') else .14
            distance = box_distance((x,point[1]-item['base'],z),(-item['w']-padding,bottom,-item['d']-padding),
                (item['w']+padding,item['ridge']+extra,item['d']+padding))
            if distance < camera_best[0]: camera_best = distance,item['name'],time
        for i,(lo,hi) in enumerate(inn):
            distance = box_distance(point,lo,hi)
            if distance < camera_best[0]: camera_best = distance,f'inn-volume-{i}',time
        terrain = point[1]-ground(point[2])
        if terrain < 1.2-tolerance: failures.append(dict(check='camera ground clearance',sceneSeconds=time,clearanceMetres=terrain))
    if camera_best[0] < .35-tolerance:
        failures.append(dict(check='conservative camera envelope',minimumClearanceMetres=camera_best[0],
            nearestBuilding=camera_best[1],sceneSeconds=camera_best[2]))
    return dict(passed=not failures, shaderSHA256=hashlib.sha256(source.encode()).hexdigest(),
        counts=dict(newTownBuildings=len(buildings),originalCloseBuildings=len(close),
            spatialBVHNodes=len(bvh['nodes']),spatialBVHLeaves=len(bvh['leaves']),cameraSamples=camera_samples),
        configuration=dict(minimumWalkWidthMetres=minimum_walk_width,roadSampleStepMetres=step,
            numericalToleranceMetres=tolerance,cameraEnvelopeClearanceMetres=.35),
        roads=roads,solidBuildingIntersections=body_pairs,roofEnvelopeIntersections=roof_pairs,
        separatedRoofsWithOverlappingProjectedEaves=roof_near_contacts,
        retainedOriginalAttachedHouseJoins=retained_joins,
        cullingBounds=dict(representation='stackless spatial BVH',buildingIDsCovered=len(bvh['buildingIDs']),
            minimumGeometryMarginMetres=minimum_margin,minimumOriginalLocalEnvelopeMarginMetres=minimum_envelope_margin,
            topologyAndEscapeLinksValidated=True,issues=bounds_issues,
            recommendedLeafBoundsWithHalfMetreMargin=required_leaves),
        camera=dict(minimumConservativeBuildingClearanceMetres=camera_best[0],nearestBuilding=camera_best[1],sceneSeconds=camera_best[2]),
        failures=failures,
        limits='Independent CPU audit of declared solid footprints and conservative envelopes. Projected eave overlaps receive a second 3D roof-envelope separating-axis check; separated roofs at different heights do not fail. Slightly skewed roof quads remain conservatively enclosed by convex hulls. Six documented original attached-house joins have bounded allowances; all new pairs are checked. Street sampling covers z=-45..90 and the declared western/outer polylines. Camera observations cover the full 360-second path but exclude small props, fences and rain; GPU scene intersections and native visual review remain required. Unsupported generator changes fail rather than reuse stale formulas.')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--root', type=Path, default=Path(__file__).resolve().parents[2], help='Project root (default: inferred from this tool)')
    parser.add_argument('--source', type=Path, help='Shader path; relative paths resolve under --root')
    parser.add_argument('--output', type=Path, help='JSON result path; relative paths resolve under --root')
    parser.add_argument('--minimum-walk-width', type=float, default=.90, help='Required clear walking corridor in metres;0 checks centerlines only (default:.90)')
    parser.add_argument('--road-step', type=float, default=.10, help='Maximum road sample spacing in metres (0<step<=.25; default:.10)')
    args = parser.parse_args()
    require(math.isfinite(args.minimum_walk_width) and 0 <= args.minimum_walk_width <= 5, 'Invalid walking width')
    require(math.isfinite(args.road_step) and 0 < args.road_step <= .25, 'Invalid road sample spacing')
    root = args.root.resolve()
    source_path = args.source or Path('Sources/Shared/PrancingPony.metalinc')
    if not source_path.is_absolute(): source_path = root/source_path
    output = args.output or Path('build/verification/bree-layout-audit.json')
    if not output.is_absolute(): output = root/output
    report = audit(source_path.read_text(),args.minimum_walk_width,args.road_step)
    report['source'] = str(source_path.resolve())
    output.parent.mkdir(parents=True,exist_ok=True)
    output.write_text(json.dumps(report,indent=2)+'\n')
    print(f"{'PASS' if report['passed'] else 'FAIL'}: Bree layout; {len(report['failures'])} failures; report: {output}")
    if not report['passed']:
        for failure in report['failures'][:12]: print(json.dumps(failure))
    return 0 if report['passed'] else 1


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (LayoutError,OSError,ValueError,TypeError,AttributeError,IndexError) as error:
        print(f'Bree layout audit failed: {error}',file=sys.stderr)
        sys.exit(2)
