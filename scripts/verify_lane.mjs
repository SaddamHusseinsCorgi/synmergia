// verify_lane.mjs - prove the installed gamestruct lane works from Synmergia.
//
// The world<->brain contract lives in the gamestruct npm package (MIT). This
// receipt imports it the way the web control client / a companion brain would
// and checks the pieces Synmergia depends on: the core tree vocabulary, the
// client (DoorClient), the Synmergia adapter's door normalizer (`doorNodes`,
// which folds the door's own observe() snapshot into the SPEC node shape), and
// the EMBEDDED binding (SPEC N27) the in-page door rides behind the wasm
// boundary.
//
// Run: npm run verify:lane   (exit 0 = the lane is installed and usable)

import { ROLES, Bridge, agent } from 'gamestruct';
import { DoorClient } from 'gamestruct/adapters/vant';
import { createDoor, createFacade } from 'gamestruct/embedded';
import { doorNodes, buildBridge } from 'gamestruct/adapters/synmergia';

let pass = 0;
let fail = 0;
function check(name, cond) {
    if (cond) { pass += 1; console.log('  ok   ', name); }
    else { fail += 1; console.log('  FAIL ', name); }
}

// 1. the core vocabulary is present
check('core: ROLES.BUTTON', ROLES && ROLES.BUTTON === 'button');
check('core: Bridge is a class', typeof Bridge === 'function');
check('core: agent.toolCatalog', typeof agent.toolCatalog === 'function');

// 2. the client + the Synmergia door normalizer are present
check('vant: DoorClient', typeof DoorClient === 'function');
check('synmergia: doorNodes', typeof doorNodes === 'function');

// 3. doorNodes folds the door's own observe() wire shape into SPEC nodes
const nodes = doorNodes({
    scene: 'Login', in_world: false,
    actions: [
        { id: 'ui:Login/Form/UsernameField', kind: 'lineedit', action: 'Username input field', disabled: false, value: '' },
        { id: 'ui:Login/Form/Buttons/LoginButton', kind: 'button', action: 'Login', disabled: false },
    ],
});
check('doorNodes: one node per actionable', nodes.length === 2);
check('doorNodes: handle survives unchanged', nodes.some((n) => n.id === 'ui:Login/Form/Buttons/LoginButton'));
check('doorNodes: a settable control advertises set_value',
    nodes.find((n) => n.id.endsWith('UsernameField'))?.actions.includes('set_value'));

// 4. a local Bridge builds the same catalog both lanes read
const b = new Bridge({ name: 'synmergia-lane-check' });
b.tree.add(null, { id: 'ui:start', role: ROLES.BUTTON, name: 'Start' });
check('bridge: agent catalog sees the handle',
    agent.toolCatalog(b).some((t) => t._handle === 'ui:start'));

// 5. the eyes + the catalog leg the lane depends on (in the contract since
//    1.1.0, still required at the 1.5.1 pin). The door serves /see;
//    DoorClient.see must exist, and catalog() must build from observe().nodes
//    (reading a world door's own snapshot through the adapter's mapNodes).
check('vant: DoorClient.see (the eyes)', typeof DoorClient.prototype.see === 'function');
check('vant: DoorClient.catalog (the tool list)', typeof DoorClient.prototype.catalog === 'function');
check('synmergia: buildBridge (the world mapping)', typeof buildBridge === 'function');

// 6. an offline DoorClient over a stub door: observe -> doorNodes -> catalog.
//    A door with a settable control advertises set_value; a door that serves
//    /see advertises the eyes tool. No network -- the stub is the fetch.
const seen = [];
globalThis.fetch = async (url, opts) => {
    const path = String(url).replace(/^https?:\/\/[^/]+/, '');
    seen.push(path);
    const body = path.startsWith('/observe')
        ? { scene: 'Login', in_world: false, actions: [
            { id: 'ui:Login/User', kind: 'lineedit', action: 'User', disabled: false, value: '' },
            { id: 'ui:Login/Go', kind: 'button', action: 'Go', disabled: false },
        ] }
        : { ok: true, path: '/tmp/frame.png', bytes: 4096 };
    return { ok: true, status: 200, json: async () => body, text: async () => JSON.stringify(body) };
};
const client = new DoorClient({ url: 'http://stub.local', token: 't', mapNodes: doorNodes });
const catalog = await client.catalog();
check('stub door: catalog builds from observe().nodes',
    catalog.ok !== false && (catalog.tools || catalog.nodes || []).length >= 2);
check('stub door: the eyes tool is advertised (serves /see)',
    (catalog.tools || catalog.nodes || []).some((t) => (t.name || '') === 'see'));
const shot = await client.see({ label: 'lane-check' });
check('stub door: see() returns the frame descriptor', shot && shot.ok === true && !!shot.path);

// 7. the third rail: the embedded binding (SPEC N27). The in-page door is in
//    the same page as its client but behind a language boundary (Godot's
//    JavaScriptBridge), so the host publishes JSON text on a side channel and
//    the client reads it back in the same turn. Drive it through the SAME
//    DoorClient a brain uses -- a transport it must never have to know about.
check('embedded: createDoor (host half)', typeof createDoor === 'function');
check('embedded: createFacade (client half)', typeof createFacade === 'function');

const railBridge = new Bridge({ name: 'synmergia-third-rail-check' });
railBridge.tree.add(null, { id: 'ui:start', role: ROLES.BUTTON, name: 'Start' });
railBridge.on('ui:start', { activate: () => 'starting' });

const railHost = createDoor(railBridge);
let railChannel = '';
const railFacade = createFacade({
    callbacks: {
        observe: () => { railChannel = railHost.observe(); },
        act: (json) => { railChannel = railHost.act(json); },
        events: (json) => { railChannel = railHost.events(json); },
    },
    read: () => railChannel,
    // The side channel is stateful; this is the same invalidator the game's
    // web client supplies as window.__synAgentClear.
    clear: () => { railChannel = ''; },
});
const railClient = new DoorClient({ embedded: railFacade });
check('embedded: DoorClient drives the facade (inProcess)',
    railClient.inProcess === true && railClient.remote === false);

const railSnap = await railClient.observe();
check('embedded: observe crosses the boundary as parsed state',
    railSnap.ok === true && (railSnap.nodes || []).some((n) => n.id === 'ui:start'));
const railAct = await railClient.act('ui:start');
check('embedded: act crosses as JSON and returns the action',
    railAct.ok === true && railAct.id === 'ui:start');
const railEvents = await railClient.events(-1);
check('embedded: events answers the N4 object shape',
    railEvents.ok === true && Array.isArray(railEvents.events));

// A callback that dies without publishing must not hand back the previous
// observe result as a successful act (the stateful-channel defect v1.5.1 fixes).
let railAlive = true;
let staleChannel = '';
const staleFacade = createFacade({
    callbacks: {
        observe: () => { staleChannel = JSON.stringify({ ok: true, frame: 9, nodes: [] }); },
        act: () => { if (railAlive) staleChannel = JSON.stringify({ ok: true, id: 'ui:start' }); },
    },
    read: () => staleChannel,
    clear: () => { staleChannel = ''; },
});
staleFacade.observe();
railAlive = false;
const stale = staleFacade.act('ui:start');
check('embedded: a dead callback refuses, never returns the previous result',
    stale.ok === false && stale.frame === undefined);

console.log(`\nLANE-VERIFY: ${pass} passed, ${fail} failed`);
process.exit(fail === 0 ? 0 : 1);
