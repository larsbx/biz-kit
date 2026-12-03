"""The service catalog: every problem we dispatch for, one microsite each.

One row per service, grouped by trade, as a readable pipe table:

    name | est | urgency | blurb | extra cues

* ``est``: labour hours (``1.5``) priced from the trade's rate card, or a flat
  price (``$79``) for flat-rate work (roadside, towing).
* ``urgency``: the default: ``E`` emergency, ``U`` urgent, ``S`` scheduled.
* cues: comma-separated phrases a customer might type. The service name is
  always a cue too. Triage scores cues by word count, so longer phrases win.

The slug (and the microsite path) is derived from the name.
"""
from __future__ import annotations

import re
from dataclasses import dataclass
from types import MappingProxyType
from typing import Optional

URGENCY = {"E": "emergency", "U": "urgent", "S": "scheduled"}

TABLE = {
"roadside": """
Jump start | $79 | E | Dead battery? A tech comes to you, jump-starts the car and tests the charging system. | dead battery, battery dead, battery is dead, won't start, need a jump, jump
Battery replacement | $149 | U | A new battery fitted where you are parked, with the old one recycled; the battery is billed at cost. | new battery, replace battery, car battery
Flat tire change | $79 | E | Your spare goes on at the roadside, and the flat is stowed for repair. | flat tire, flat, spare tire, blowout, blew a tire
Tire inflation | $69 | U | Low-pressure tires topped up and checked for slow leaks. | low tire, tire pressure, tire light, air in tire
Fuel delivery | $89 | E | Enough fuel delivered to get you to a station; fuel is billed at cost. | out of gas, ran out of gas, ran out of fuel, out of fuel, empty tank, fuel
Wrong fuel drain | $249 | U | Wrong fuel in the tank? It's drained and flushed before the engine is damaged. | wrong fuel, diesel in gas car, gas in diesel, misfuel
Car lockout | $89 | E | Keys locked inside? We open the car without damaging it. | locked keys in car, keys in car, keys in my car, locked my keys, locked out of my car, car lockout
Car key replacement | $199 | U | Lost car key or fob cut and programmed on the spot for most makes. | lost car key, car key, key fob, fob, transponder key
Winch out | $129 | E | Stuck in mud, snow, sand or a ditch? We winch you back onto solid ground. | stuck in mud, stuck in snow, stuck in the snow, stuck in ditch, in a ditch, stuck, winch
Overheating check | $99 | U | Engine running hot? We find the cause, top up coolant and say whether it is safe to drive. | overheating, overheated, temperature gauge, coolant, steam from hood
Motorcycle roadside assist | $99 | E | Jump, tire, fuel and lockout help for motorcycles. | motorcycle, motorbike, bike won't start
RV roadside assist | $149 | E | Roadside help sized for motorhomes, campers and travel trailers. | rv, motorhome, camper
Trailer tire change | $109 | E | Flat on a utility, boat or horse trailer changed at the roadside. | trailer tire, trailer flat
EV mobile charge | $119 | E | Out of charge? A mobile charger adds enough range to reach a station. | ev out of charge, out of charge, electric car dead, ev battery dead, ev dead
Headlight and bulb replacement | $79 | S | Headlight, tail and brake bulbs replaced where you park. | headlight, brake light, bulb out, tail light
Wiper blade replacement | $49 | S | New wiper blades fitted at home, at work or at the roadside. | wipers, wiper blades
Windshield chip repair | $89 | S | A small chip is resin-filled before it spreads into a crack. | windshield chip, chip in windshield, cracked windshield
Starter and alternator diagnosis | $119 | U | Clicking, but nothing turns over? We test the starter, alternator and battery on site. | alternator, starter, clicking when i turn the key, clicking noise
Commercial truck roadside | $199 | E | Roadside service for semis, box trucks and work vans, with air lines, batteries and minor repairs. | semi, big rig, tractor trailer, box truck breakdown, commercial truck, air line
Heavy-duty tire service | $249 | E | Steer, drive and trailer tires for Class 6–8 trucks, changed where the truck stopped. | semi tire, truck tire, heavy duty tire, drive tire, steer tire
Reefer unit roadside | $229 | E | Refrigerated trailer unit down? A tech keeps the load cold and gets the unit running. | reefer, reefer unit, refrigerated trailer
""",
"towing": """
Local tow | $125 | E | A tow to the shop or home of your choice, first 10 miles included. | tow, towing, need a tow, broke down, breakdown, won't move, car died
Long-distance tow | $299 | U | A tow to another city or state, quoted by the mile. | long distance tow, tow to another city, tow to another state
Flatbed tow | $175 | U | A flatbed for AWD, lowered, luxury or damaged cars. | flatbed, awd, all wheel drive, lowered car
Accident recovery tow | $225 | E | Clean-up and a tow after a collision, with photos for your insurer. | accident, crash, collision, wreck, fender bender
Motorcycle tow | $149 | U | A motorcycle on a dedicated bike trailer with soft tie-downs. | motorcycle tow, tow my motorcycle, tow my bike
Medium-duty tow | $295 | E | Box trucks, rental trucks, dually pickups and work vans. | box truck tow, u-haul, dually, work van, shuttle bus
Heavy-duty tow | $495 | E | A rotator or heavy wrecker for semis, buses and loaded trailers. | semi tow, bus tow, heavy duty tow, tractor trailer tow, rotator
Off-road recovery | $295 | E | Recovery from trails, beaches and fields where a normal tow truck can't reach. | off road, stuck in sand, trail, beach
Parking garage tow | $199 | U | Low-clearance trucks for underground and parking-structure tows. | parking garage, low clearance, underground garage
Classic and exotic transport | $349 | S | Enclosed or soft-strap transport for classic, exotic and show cars. | classic car, exotic car, enclosed transport, show car
Equipment hauling | $299 | S | Forklifts, skid steers and small excavators moved on a lowboy. | forklift, skid steer, excavator, equipment transport, lowboy
Junk car removal | $99 | S | Junk, scrap or abandoned vehicles removed, with title paperwork handled. | junk car, scrap car, abandoned car, sell my junk car
Shop transport | $149 | S | A scheduled tow to your mechanic or dealer. | take my car to the shop, tow to mechanic, tow to dealer
RV tow | $395 | U | Heavy wreckers for motorhomes and fifth wheels. | rv tow, motorhome tow, fifth wheel
Boat trailer tow | $249 | S | Your boat and trailer moved to storage, a ramp or the shop. | boat trailer, tow my boat, boat tow
""",
"plumbing": """
Burst pipe repair | 2 | E | We stop the water, cut out the split section and re-pipe it. | burst pipe, pipe burst, split pipe, pipe broke, water everywhere
Frozen pipe thawing | 1.5 | E | Frozen lines are thawed safely and checked for splits before the water comes back on. | frozen pipe, pipes frozen, pipes are frozen
Leaking pipe repair | 1.5 | U | Pinhole and joint leaks found and fixed before they rot the cabinet or the ceiling. | leaking pipe, pipe leak, leak under sink, leaking under sink, leak, leaking, ceiling leak
Clogged drain | 1 | U | Sink, tub and shower drains snaked and cleared. | clogged drain, slow drain, drain clog, sink clogged, clogged sink, drain
Clogged toilet | 1 | U | A toilet that's clogged or overflowing, augered and cleared. | toilet clogged, clogged toilet, toilet overflowing, toilet backed up
Running toilet repair | 1 | S | A flapper, fill valve or flush valve replaced so the water stops running. | running toilet, toilet keeps running, flapper, toilet running
Toilet installation | 2 | S | Your old toilet removed and a new one set, sealed and leak-tested. | new toilet, install toilet, replace toilet, install a toilet
Faucet repair | 1 | S | Drips and leaks fixed with new cartridges, seals or valves. | leaky faucet, dripping faucet, faucet drip, faucet leaking, faucet
Faucet installation | 1.5 | S | A kitchen or bathroom faucet installed with new supply lines. | new faucet, install faucet, replace faucet, install a faucet
Garbage disposal repair | 1 | S | A disposal that's jammed, humming or leaking, freed or repaired. | garbage disposal, disposal jammed, disposal humming, disposal leaking
Garbage disposal installation | 1.5 | S | A new disposal installed and wired to the existing switch. | install disposal, new disposal, replace disposal
Water heater repair | 1.5 | U | No hot water? We fix pilots, elements, thermostats and valves. | no hot water, water heater, pilot light, hot water
Water heater replacement | 4 | U | A tank water heater replaced, with the old one hauled away. | replace water heater, new water heater, water heater leaking
Tankless water heater installation | 6 | S | A tankless heater installed, with venting and gas or electric sized to suit. | tankless, tankless water heater, on demand water heater
Sewer line clog | 2 | E | A main line backing up into tubs or floor drains, cleared. | sewer backup, sewage, sewer line, main line clog, backing up, sewer
Sewer camera inspection | 1.5 | S | A camera run down the sewer line to find roots, sags and breaks. | camera inspection, sewer scope, sewer camera
Hydro jetting | 2.5 | S | High-pressure jetting to scour grease and roots out of the lines. | hydro jet, jetting, hydrojet
Sump pump repair | 1.5 | E | Pump failed and the basement taking water? We get it pumping again. | sump pump, basement flooding, sump pump failed
Sump pump installation | 3 | S | A new or backup sump pump with check valve and alarm. | install sump pump, new sump pump, backup sump pump
Shower valve repair | 2 | S | A dripping shower or the wrong temperature, fixed at the valve. | shower valve, shower dripping, shower temperature, shower leaking
Low water pressure diagnosis | 1.5 | S | We trace weak pressure to its cause: regulator, valve, scale or a leak. | low water pressure, weak water pressure, water pressure
Main shut-off valve replacement | 2.5 | S | A seized or leaking main shut-off replaced with a quarter-turn valve. | main shut off, shutoff valve, main valve, shut off valve
Gas line installation | 3 | S | A licensed gas line run for a range, dryer, grill or heater. | gas line, gas stove hookup, gas dryer hookup, gas range hookup
Water softener installation | 3 | S | A softener or filtration system installed with a bypass. | water softener, hard water, water filtration
Repipe estimate | 1 | S | Galvanized or polybutylene pipes assessed and a whole-house repipe quoted. | repipe, galvanized pipes, polybutylene, old pipes
Dishwasher hookup | 1.5 | S | A dishwasher water, drain and power connected and leak-tested. | dishwasher install, dishwasher hookup, install dishwasher
Washing machine leak | 1 | U | Washer hoses, valves and standpipes repaired or replaced. | washing machine, washer hose, washer leaking, washing machine leaking
Outdoor spigot repair | 1 | S | A leaking or frozen hose bib replaced with a frost-free one. | spigot, hose bib, outdoor faucet
Backflow testing | 1 | S | Certified backflow testing, with the paperwork filed for your water utility. | backflow, backflow test, backflow preventer
Slab leak detection | 2 | U | A hidden leak under the slab found by sound and thermal imaging. | slab leak, water bill high, hot spot on floor, high water bill
Fridge water line installation | 1 | S | An ice maker or water dispenser line run and connected. | ice maker, fridge water line, refrigerator line
""",
"electrical": """
Power outage troubleshooting | 1.5 | U | Part or all of the house dark? We find the fault between the meter and the outlet. | no power, power out, lost power, half the house, power outage
Tripping breaker repair | 1.5 | U | A breaker that keeps tripping, traced to the overload or fault. | breaker keeps tripping, tripping breaker, breaker tripped, breaker trips
Dead outlet repair | 1 | S | A dead outlet traced and repaired: tripped GFCI, loose wire or a failed device. | dead outlet, outlet not working, outlet dead, outlets dead, outlets are dead
Sparking outlet repair | 1 | E | An outlet or switch that sparks or buzzes, made safe and replaced. | sparking outlet, outlet sparks, sparks, sparking, buzzing outlet
GFCI outlet installation | 1 | S | GFCI protection added in kitchens, baths, garages and outdoors. | gfci, gfi, ground fault
Outlet installation | 1 | S | New outlets added where you need them, including USB and 20-amp outlets. | new outlet, add outlet, install outlet, more outlets, usb outlet
Light fixture installation | 1 | S | A pendant, chandelier or flush mount hung and wired. | light fixture, install light, hang light, chandelier, pendant
Ceiling fan installation | 1.5 | S | A ceiling fan mounted on a fan-rated box and wired with its controls. | ceiling fan, install fan
Recessed lighting installation | 3 | S | Recessed LED lights laid out, cut in and wired on a dimmer. | recessed lights, can lights, pot lights, recessed lighting
Light switch and dimmer replacement | 0.75 | S | Switches, dimmers and three-way switches replaced or upgraded. | light switch, dimmer, switch not working, three way switch
Flickering lights diagnosis | 1.5 | U | Lights that flicker or dim, traced to the loose neutral or overloaded circuit. | flickering lights, lights flicker, lights dimming, lights flickering
Electrical panel upgrade | 8 | S | A fuse box or undersized panel upgraded, with the permit and inspection handled. | panel upgrade, 200 amp, fuse box, service upgrade, electrical panel, panel
Circuit breaker replacement | 1.5 | U | A worn or damaged breaker replaced like-for-like. | replace breaker, bad breaker, breaker replacement, breaker
EV charger installation | 4 | S | A Level 2 charger installed on a dedicated circuit, with the permit filed. | ev charger, level 2 charger, car charger, electric car charger, home charger
Generator hookup | 4 | S | A transfer switch or interlock fitted so a generator can power the house safely. | generator, transfer switch, interlock, generator hookup
Smoke detector installation | 1 | S | Hard-wired, interconnected smoke alarms installed or replaced. | smoke detector, smoke detectors, smoke alarm, smoke alarm chirping
Carbon monoxide detector installation | 1 | S | CO alarms installed near bedrooms and fuel-burning appliances. | co detector, carbon monoxide detector, co alarm install
Outdoor lighting installation | 3 | S | Landscape, flood and security lights installed, with timers or sensors. | landscape lighting, outdoor lights, flood light, security light, motion light
Hot tub wiring | 4 | S | A dedicated GFCI circuit and disconnect for a hot tub or spa. | hot tub, spa wiring, jacuzzi
Whole-house surge protection | 1.5 | S | A surge protector at the panel to guard appliances and electronics. | surge protector, surge protection, power surge
Electrical inspection | 2 | S | A safety inspection for a home purchase, insurance or old wiring. | electrical inspection, home inspection, aluminum wiring, wiring inspection
Dedicated circuit installation | 3 | S | A new 120 V or 240 V circuit for a shop tool, appliance or AC. | dedicated circuit, 240v, new circuit, 220v
Doorbell wiring | 1 | S | A wired or video doorbell installed with its transformer. | doorbell, video doorbell, doorbell not working
Bathroom exhaust fan installation | 1.5 | S | A bath fan installed and vented outside, with a timer switch. | bathroom fan, exhaust fan, bath fan
Rewiring estimate | 1 | S | Knob-and-tube or ungrounded wiring assessed and a rewire quoted. | knob and tube, rewire, old wiring, ungrounded
Wiring repair | 1.5 | U | Damaged, chewed or loose wiring repaired to code. | wiring, bad wiring, exposed wire, loose wire, shock, got shocked
""",
"hvac": """
No heat repair | 2 | E | House going cold? We diagnose and restore heat today. | no heat, heat not working, house is cold, heater not working, heater
Furnace repair | 2 | U | Furnaces that won't light, short-cycle or blow cold, repaired. | furnace, furnace not working, furnace won't turn on, furnace died
Furnace replacement | 8 | S | A furnace sized, installed and commissioned, with the old unit removed. | new furnace, replace furnace, furnace replacement
Furnace tune-up | 1.5 | S | A safety check and clean before the heating season. | furnace maintenance, furnace tune up, heating tune up, furnace service
AC repair | 2 | U | AC not cooling or blowing warm? Diagnosed and repaired. | ac not working, a/c, ac unit, air conditioner, not cooling, blowing warm, ac broken, ac
AC tune-up | 1.5 | S | Coil clean, refrigerant check and electrical test before the summer. | ac maintenance, ac tune up, ac service
AC installation | 8 | S | Central air sized to the house and installed with the line set. | new ac, install ac, central air, ac replacement, replace ac
Heat pump repair | 2 | U | Heat pumps that won't heat, cool or defrost, repaired. | heat pump, heat pump not working
Mini-split installation | 8 | S | A ductless mini-split for a room, addition or garage. | mini split, ductless, ductless mini split
Mini-split repair | 2 | U | A mini-split that isn't cooling, is leaking or shows an error code, repaired. | mini split not working, mini split leaking, mini split error
Boiler repair | 2.5 | E | Boilers and cold radiators brought back into service. | boiler, radiator cold, radiators, boiler not working
Thermostat installation | 1 | S | A smart or programmable thermostat installed, wired and set up. | thermostat, smart thermostat, programmable thermostat, c wire
Refrigerant leak repair | 2.5 | U | Leaks found and sealed, and the system recharged to spec. | refrigerant, freon, ice on ac line, frozen coil, refrigerant leak
Duct cleaning | 3 | S | Supply and return ducts cleaned with negative-pressure equipment. | duct cleaning, dirty ducts, clean ducts
Ductwork repair | 3 | S | Leaking, crushed or disconnected ducts sealed and repaired. | ductwork, duct leak, duct repair, disconnected duct
Indoor air quality | 1 | S | Air purifiers, UV lights and better filtration installed. | air purifier, air quality, uv light, air filter
Humidifier installation | 2 | S | A whole-house humidifier or dehumidifier installed on the system. | humidifier, dehumidifier, humidity
Commercial refrigeration repair | 3 | E | Walk-in coolers, freezers and reach-ins brought back to temperature. | walk in cooler, walk in freezer, commercial fridge, cooler not cooling, commercial refrigeration
Gas fireplace service | 1.5 | S | A gas fireplace cleaned, relit and safety-checked. | gas fireplace, fireplace pilot, fireplace won't light
Condensate drain clog | 1 | U | AC leaking water? The condensate line and pan cleared. | condensate, ac leaking water, drain pan, condensate line
""",
"locksmith": """
House lockout | 0.5 | E | Locked out of your home? We get you back in without damage. | locked out of my house, locked out of house, house lockout, locked out of apartment, locked out of my apartment, locked out of my home, locked out, lockout
Business lockout | 0.75 | E | Locked out of an office, store or warehouse, opened on site. | locked out of office, locked out of store, business lockout, locked out of my office, locked out of the shop
Lock rekey | 0.75 | S | Old keys stop working and new keys are cut, without replacing the locks. | rekey, re-key, rekey locks, new keys after moving
Lock replacement | 1 | S | Broken or worn locks replaced with new hardware. | replace lock, new lock, broken lock, lock broken, lock
Deadbolt installation | 1 | S | A deadbolt drilled and fitted with a reinforced strike. | deadbolt, install deadbolt
Smart lock installation | 1 | S | A keypad or smart lock installed and paired with your phone. | smart lock, keypad lock, keyless entry
Lost house key replacement | 0.75 | U | Lost your keys? The lock is rekeyed and new keys cut. | lost key, lost my keys, lost house key, keys, lost keys
Key duplication | 0.5 | S | Spare keys cut on site, including restricted keys. | copy keys, duplicate key, spare key, key copy
Broken key extraction | 0.75 | U | A broken key pulled out of the lock and a new key cut. | broken key, key broke, key stuck in lock, key snapped
Mailbox lock replacement | 0.5 | S | A mailbox lock replaced, with new keys. | mailbox lock, mailbox key
Safe opening | 1.5 | U | Locked or malfunctioning safes opened, with the combination reset. | safe, locked safe, forgot safe combination, safe won't open
Master key system | 3 | S | A master-keyed system designed and installed for a building or business. | master key, master key system
Door closer and panic bar repair | 1.5 | S | Commercial door closers and exit devices adjusted or replaced. | door closer, panic bar, push bar, exit device
Gate lock installation | 1 | S | Locks and latches for gates, fences and sheds. | gate lock, gate latch, shed lock
High-security lock installation | 1.5 | S | Bump- and pick-resistant locks with restricted keys. | high security lock, bump proof, pick proof
Tenant lock change | 1 | U | Locks changed between tenants or after a move-out. | lock change, change locks, tenant moved out, change the locks
Window lock repair | 0.75 | S | Window locks and sash latches repaired or replaced. | window lock, window latch
""",
"handyman": """
TV mounting | 1.5 | S | A TV mounted on studs or masonry, with the cables hidden. | mount tv, tv mounting, hang tv, mount a tv, tv mount
Furniture assembly | 2 | S | Flat-pack furniture assembled, levelled and anchored. | assemble, furniture assembly, ikea, assembly
Drywall repair | 2 | S | Holes and cracks patched, textured and ready to paint. | drywall, hole in wall, patch, patch drywall
Interior painting | 6 | S | Rooms, trim and touch-ups painted, with furniture covered and moved. | paint, painting, touch up paint, paint a room
Door repair | 1.5 | S | Sticking, sagging or rattling doors adjusted and repaired. | door sticking, door won't close, door repair, door hinge, door
Door installation | 3 | S | Interior or exterior doors hung, trimmed and hardware fitted. | install door, new door, replace door, prehung door
Shelf and decor hanging | 1 | S | Shelves, mirrors and art hung level, on anchors rated for the load. | shelf, shelves, hang pictures, mirror, hang
Blinds and curtain installation | 1 | S | Blinds, shades and curtain rods measured and installed. | blinds, curtain rod, curtains, shades
Caulking and grout repair | 1.5 | S | Tubs, showers and sinks recaulked, and cracked grout renewed. | caulk, grout, recaulk, regrout
Tile repair | 2 | S | Cracked or loose tiles replaced and matched. | cracked tile, tile repair, loose tile
Fence repair | 3 | S | Posts, panels and gates repaired or reset. | fence, fence post, fence repair, gate
Deck repair | 4 | S | Rotten boards, loose railings and stairs repaired. | deck, deck board, railing, deck stairs
Gutter cleaning | 2 | S | Gutters cleared, downspouts flushed and loose hangers fixed. | gutter, gutters, downspout
Pressure washing | 3 | S | Driveways, siding, decks and patios pressure-washed. | pressure wash, power wash, pressure washing
Weatherstripping | 1 | S | Drafty doors and windows sealed with new stripping and sweeps. | draft, weatherstripping, door sweep, drafty
Window screen repair | 1 | S | Torn window and door screens rescreened. | screen, window screen, screen door, torn screen
Baby-proofing | 2 | S | Gates, anchors, latches and outlet covers fitted throughout. | childproof, baby proofing, baby gate, childproofing
Grab bar installation | 1 | S | Grab bars and handrails anchored for safety. | grab bar, handrail, safety rail
Appliance installation | 1.5 | S | Microwaves, range hoods and other electric appliances installed. | install microwave, range hood, install appliance, over the range microwave
Trim and carpentry | 2 | S | Baseboard, casing, crown and small carpentry jobs. | trim, baseboard, crown molding, carpentry
Smart home setup | 1 | S | Cameras, hubs and Wi-Fi devices mounted and set up. | smart home, wifi camera, security camera
Holiday light hanging | 2 | S | Holiday lights hung safely, and taken down after the season. | christmas lights, holiday lights
Heavy item moving | 2 | S | Two pairs of hands to move appliances and heavy furniture. | move furniture, heavy lifting, move a couch
Junk removal | 1.5 | S | Small loads of junk hauled away and disposed of responsibly. | junk removal, haul away, get rid of
Cabinet repair | 1 | S | Cabinet doors, hinges and drawer slides adjusted or replaced. | cabinet, cabinet door, drawer, drawer slide
General repair | 1 | S | Odd jobs and small repairs around the house, billed by the hour. | fix, repair, handyman, odd jobs, small jobs
""",
}

FALLBACK = "general-repair"


@dataclass(frozen=True)
class Service:
    slug: str
    trade: str
    name: str
    hours: float                 # labour estimate (0 for flat-rate)
    flat: Optional[int]          # flat price, USD, if flat-rate
    urgency: str                 # default urgency
    blurb: str
    cues: tuple[str, ...]


def slugify(name: str) -> str:
    return re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-")


def _parse(trade: str, row: str) -> Service:
    name, est, urg, blurb, cues = (c.strip() for c in row.split("|"))
    flat = int(est[1:]) if est.startswith("$") else None
    return Service(
        slug=slugify(name), trade=trade, name=name,
        hours=0.0 if flat else float(est), flat=flat, urgency=URGENCY[urg], blurb=blurb,
        cues=tuple(dict.fromkeys([name.lower(), *(c.strip().lower() for c in cues.split(",") if c.strip())])),
    )


SERVICES = MappingProxyType({
    s.slug: s
    for trade, block in TABLE.items()
    for s in (_parse(trade, r) for r in block.strip().splitlines() if r.strip())
})


def by_trade(trade: str) -> tuple[Service, ...]:
    return tuple(s for s in SERVICES.values() if s.trade == trade)
