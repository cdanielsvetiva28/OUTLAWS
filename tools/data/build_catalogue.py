"""Writes data/vehicles.json (every car in the game) and data/tuning/*.tres (one handling file per car class).

    python3 tools/data/build_catalogue.py            vehicles.json, plus any tuning file that does not exist yet
    python3 tools/data/build_catalogue.py --tuning   also overwrites the tuning files, losing edits made in the inspector

Deterministic: the same script always gives the same catalogue. Names are invented; no real makes or models.
Body dimensions come from data/bodies.json, written by tools/blender/build_cars.py.
"""
import json
import os
import random
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'data')

# class: only what differs from the defaults in scripts/vehicle/car_tuning.gd
TUNING = {
    'street': dict(peak_slip=6.5, shape_c=1.42, load_sensitivity=.15, spring_front=1.6, spring_rear=1.6, damping=.55, anti_roll_front=.55,
                   anti_roll_rear=.35, camber_front=-1.2, camber_rear=-1.0, downforce_front=.35, downforce_rear=.40, shift_up_time=.22, shift_down_time=.16,
                   ratio_spread=4.6, drift_assist=.85, traction_control=.8, torque_curve=[(0, .6), (.3, .9), (.5, 1), (.75, .96), (1, .80)]),
    'muscle': dict(peak_slip=7.0, shape_c=1.40, load_sensitivity=.16, spring_front=1.75, spring_rear=1.65, damping=.55, anti_roll_front=.60,
                   anti_roll_rear=.50, camber_front=-1.6, camber_rear=-1.2, downforce_front=.6, downforce_rear=.7, shift_up_time=.19, shift_down_time=.14,
                   ratio_spread=4.0, drift_assist=.75, drift_angle_max=46., drift_rear_grip=.76, traction_control=.55,
                   torque_curve=[(0, .75), (.2, .93), (.45, 1), (.7, .95), (.88, .84), (1, .66)]),
    'tuner': dict(peak_slip=6.0, shape_c=1.44, load_sensitivity=.12, spring_front=2.1, spring_rear=2.0, anti_roll_front=.55, anti_roll_rear=.60,
                  camber_front=-2.8, camber_rear=-1.6, downforce_front=.9, downforce_rear=1.1, shift_up_time=.13, shift_down_time=.10, ratio_spread=4.4,
                  turbo_share=.42, spool_time=.75, spool_from=.34, blow_off_delay=.06, drift_assist=.80, drift_angle_max=48., traction_control=.65,
                  torque_curve=[(0, .45), (.3, .72), (.5, 1), (.75, .98), (.9, .90), (1, .74)]),
    'rally': dict(peak_slip=7.5, shape_c=1.36, load_sensitivity=.12, spring_front=1.8, spring_rear=1.8, damping=.70, anti_roll_front=.45, anti_roll_rear=.60,
                  camber_front=-2.0, camber_rear=-1.5, downforce_front=.8, downforce_rear=1.0, shift_up_time=.11, shift_down_time=.08, ratio_spread=4.8,
                  turbo_share=.38, spool_time=.45, spool_from=.26, blow_off_delay=.05, drift_assist=.70, drift_angle_max=40., traction_control=.8, launch_grip=.82,
                  torque_curve=[(0, .5), (.25, .85), (.45, 1), (.7, .98), (.9, .84), (1, .70)]),
    'exotic': dict(peak_slip=5.2, shape_c=1.40, load_sensitivity=.10, spring_front=2.3, spring_rear=2.4, damping=.68, anti_roll_front=.70, anti_roll_rear=.55,
                   camber_front=-2.6, camber_rear=-1.8, downforce_front=1.2, downforce_rear=1.4, shift_up_time=.08, shift_down_time=.06, ratio_spread=4.0,
                   drift_assist=.70, drift_angle_max=36., drift_rear_grip=.84, traction_control=.8,
                   torque_curve=[(0, .5), (.3, .78), (.55, .95), (.75, 1), (.9, .97), (1, .86)]),
    'hyper': dict(peak_slip=4.8, shape_c=1.38, load_sensitivity=.09, spring_front=2.6, spring_rear=2.7, damping=.72, anti_roll_front=.80, anti_roll_rear=.65,
                  camber_front=-3.0, camber_rear=-2.0, downforce_front=1.8, downforce_rear=2.1, shift_up_time=.05, shift_down_time=.04, ratio_spread=3.8,
                  turbo_share=.25, spool_time=.35, spool_from=.22, blow_off_delay=.04, drift_assist=.65, drift_angle_max=32., drift_rear_grip=.86,
                  traction_control=.9, launch_grip=.76, torque_curve=[(0, .8), (.2, .95), (.45, 1), (.7, .97), (.9, .90), (1, .80)]),
    'police': dict(peak_slip=6.4, shape_c=1.36, load_sensitivity=.13, spring_front=1.95, spring_rear=1.95, damping=.65, anti_roll_front=.60, anti_roll_rear=.45,
                   camber_front=-1.8, camber_rear=-1.3, downforce_front=.8, downforce_rear=.9, shift_up_time=.14, shift_down_time=.10, ratio_spread=4.4,
                   drift_assist=.5, traction_control=.9, launch_grip=.85, torque_curve=[(0, .7), (.25, .92), (.5, 1), (.75, .96), (1, .76)]),
    'suv': dict(peak_slip=7.8, shape_c=1.34, load_sensitivity=.17, spring_front=1.65, spring_rear=1.7, damping=.75, anti_roll_front=1.1, anti_roll_rear=.95,
                camber_front=-1.0, camber_rear=-.8, downforce_front=.3, downforce_rear=.3, shift_up_time=.18, shift_down_time=.13, ratio_spread=4.8,
                drift_assist=.3, drift_angle_max=28., traction_control=1., torque_curve=[(0, .75), (.2, .95), (.45, 1), (.7, .93), (1, .70)]),
}

# hand-made cars, in the order the garage shows them
HERO = [
    dict(id='sable', name='SABLE COUPE', tier=1, cls='street', model='sable', mass=1290, power=148, top=61, grip=1.26, rear=1., gears=6, redline=7200,
         sound='engine_four', price=0, starter=True, blurb='Stock street coupe. Everybody starts somewhere.'),
    dict(id='shango', name='SHANGO V8', tier=2, cls='muscle', model='shango', mass=1580, power=430, top=78, grip=1.42, rear=1., gears=6, redline=7000,
         sound='engine_v8', price=68000, blurb='Torque first, questions later. Loves to step out.'),
    dict(id='kaze', name='KAZE RS', tier=2, cls='tuner', model='kaze', mass=1320, power=350, top=74, grip=1.55, rear=1., gears=6, redline=8400,
         sound='engine_six', price=74000, blurb='Balanced, revvy, and happiest sideways.'),
    dict(id='veld', name='VELD RALLY', tier=2, cls='rally', model='veld', mass=1260, power=320, top=71, grip=1.60, rear=.5, gears=6, redline=7600,
         sound='engine_four', price=70000, blurb='All-wheel drive. Brilliant in the wet.'),
    dict(id='mirage', name='MIRAGE GT', tier=3, cls='exotic', model='mirage', mass=1430, power=540, top=88, grip=1.68, rear=.75, gears=7, redline=9000,
         sound='engine_v10', price=265000, blurb='Mid-engined and merciless. Punishes sloppy braking.'),
]
POLICE = [
    dict(id='police', name='CRUISER', cls='police', model='police', mass=1700, power=400, top=76, grip=1.50, rear=.6, gears=6, redline=7000, sound='engine_v8'),
    dict(id='police_suv', name='HEAVY INTERCEPTOR', cls='suv', model='police_suv', mass=2650, power=560, top=74, grip=1.42, rear=.5, gears=7, redline=6400, sound='engine_v8'),
    dict(id='police_tac', name='TACTICAL INTERCEPTOR', cls='police', model='police_tac', mass=1560, power=640, top=93, grip=1.70, rear=.55, gears=7, redline=8600, sound='engine_v10'),
]
MAKERS = ['ADEBAYO', 'TARVEN', 'KUROHANA', 'VOLKHARD', 'SERRANO', 'BLACKMERE', 'HALCYON', 'ORYX', 'LINGXI', 'MARLOWE', 'IMPALA CAPE', 'NORDVIK', 'CASSINI', 'REDLINE WORKS']
MODELS = ['ECHO', 'PIKE', 'LANCET', 'DELTA', 'RONIN', 'HARRIER', 'ONYX', 'VECTOR', 'TEMPEST', 'COBRAX', 'NOVA', 'SALVO', 'PHANTOM', 'RAPTORA', 'CINDER', 'QUILL', 'BASALT',
          'ZEPHYR', 'MAKO', 'TALON', 'EMBER', 'HALO', 'RIOT', 'AXIOM', 'WRAITHE', 'JACKAL', 'SIROCCA', 'KESTREL', 'OBSIDIAN', 'TITANE', 'VALKYR', 'MONSOON']
SUFFIX = {1: ['', 'S', 'LX', 'SPORT'], 2: ['RS', 'GT', 'TURBO', 'EVO'], 3: ['GTX', 'SV', 'SPIDER', 'R'], 4: ['ZERO', 'APEX', 'ONE', 'OMEGA']}
# tier: count to generate, (class, bodies, sounds), kW, kg, m/s, grip, price, rep level
TIERS = {
    1: (29, [('street', ['sable', 'sable_sedan', 'veld_city'], ['engine_four', 'engine_six'])], (95, 215), (1040, 1520), (52, 66), (1.18, 1.36), (6500, 34000), (1, 4)),
    2: (29, [('tuner', ['kaze', 'kaze_wide', 'sable'], ['engine_six', 'engine_four']), ('muscle', ['shango', 'shango_long'], ['engine_v8']),
             ('rally', ['veld', 'veld_city'], ['engine_four'])], (230, 430), (1180, 1690), (67, 80), (1.38, 1.60), (38000, 128000), (4, 9)),
    3: (28, [('exotic', ['mirage', 'mirage_spider', 'kaze_wide'], ['engine_v10', 'engine_six']), ('muscle', ['shango_long'], ['engine_v8'])],
        (440, 640), (1290, 1640), (81, 92), (1.60, 1.76), (150000, 620000), (9, 15)),
    4: (18, [('hyper', ['mirage', 'mirage_long', 'mirage_spider'], ['engine_v10', 'engine_v8'])], (720, 1300), (1150, 1590), (94, 116), (1.76, 1.98), (900000, 4200000), (15, 24)),
}
BLURB = {'street': ['Honest, light and cheap to fix.', 'Nobody looks twice. Useful.', 'Better than it has any right to be.'],
         'tuner': ['Waits for boost, then does not wait.', 'Built in a lock-up, feared on the ring road.', 'All angle, no apology.'],
         'muscle': ['Wide, loud and always in a hurry.', 'The rear tyres are a consumable.', 'Straight lines are its first language.'],
         'rally': ['Rain is just more grip for you.', 'Short, square and unbothered by kerbs.', 'Launches like a dropped lift.'],
         'exotic': ['Sharp enough to cut the lap in half.', 'Every input counts.', 'Sounds expensive because it is.'],
         'hyper': ['Bends the horizon.', 'Built to embarrass aircraft.', 'There are eleven. Ten are in vaults.']}


def catalogue():
    r = random.Random(1987)
    bodies = json.load(open(os.path.join(ROOT, 'bodies.json')))
    out = [dict(c) for c in HERO]
    names = {c['name'] for c in out}
    for tier, (n, mix, kw, kg, top, grip, price, rep) in TIERS.items():
        for i in range(n):
            f = i/(n-1)                                        # position inside the tier: price, pace and rep rise together
            cls, body, snd = mix[i % len(mix)]
            while True:
                name = f'{r.choice(MAKERS)} {r.choice(MODELS)} {r.choice(SUFFIX[tier])}'.strip()
                if name not in names:
                    break
            names.add(name)

            def pick(a, wob):
                return a[0]+(a[1]-a[0])*min(max(f+r.uniform(-wob, wob), 0), 1)
            out.append(dict(
                id=f't{tier}_{i+1:02d}', name=name, tier=tier, cls=cls, model=body[i % len(body)], mass=round(kg[1]-(pick(kg, .25)-kg[0])*.8, -1),
                power=round(pick(kw, .08)), top=round(pick(top, .06), 1), grip=round(pick(grip, .10), 3), rear=.5 if cls == 'rally' else .6 if cls == 'hyper' else 1.,
                gears={1: 5+i % 2, 2: 6, 3: 7, 4: 8}[tier], redline=round(r.uniform(6600, 9000) if cls != 'muscle' else r.uniform(6200, 7200), -2),
                sound=snd[i % len(snd)], price=int(round(price[0]*(price[1]/price[0])**f, -2)), blurb=r.choice(BLURB[cls])))
    for c in out:
        rep = TIERS[c['tier']][7]
        peers = sorted(q['price'] for q in out if q['tier'] == c['tier'])
        c['requiredRepLevel'] = 1 if c.get('starter') else rep[0]+round((rep[1]-1-rep[0])*peers.index(c['price'])/(len(peers)-1))
    cars = {}
    for c in out+[dict(p, hidden=True, tier=0, price=0, requiredRepLevel=0, blurb='') for p in POLICE]:
        i = c.pop('id')
        c['class'] = c.pop('cls')
        b = bodies[c['model']]
        cars[i] = {**c, **b}
    return cars


def tres(cls, v):
    def val(x):
        if isinstance(x, list):
            return 'PackedVector2Array('+', '.join(f'{a}, {b}' for a, b in x)+')'
        return repr(float(x))
    head = '[gd_resource type="Resource" script_class="CarTuning" load_steps=2 format=3]\n\n' \
           '[ext_resource type="Script" path="res://scripts/vehicle/car_tuning.gd" id="1"]\n\n[resource]\nscript = ExtResource("1")\n'
    return head+''.join(f'{k} = {val(x)}\n' for k, x in v.items())


if __name__ == '__main__':
    cars = catalogue()
    with open(os.path.join(ROOT, 'vehicles.json'), 'w') as f:
        f.write('{\n'+',\n'.join(f'  {json.dumps(k)}: {json.dumps(v)}' for k, v in cars.items())+'\n}\n')
    os.makedirs(os.path.join(ROOT, 'tuning'), exist_ok=True)
    for cls, v in TUNING.items():
        p = os.path.join(ROOT, 'tuning', cls+'.tres')
        if '--tuning' in sys.argv or not os.path.exists(p):
            open(p, 'w').write(tres(cls, v))
    n = {t: sum(c['tier'] == t for c in cars.values()) for t in range(5)}
    print(f'{len(cars)} vehicles, by tier {n}')
