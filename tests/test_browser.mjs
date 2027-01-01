// Uses the browser version like a user would, in a real Chrome or Edge:
// node tests/test_browser.mjs
//
// Export both browser presets first. The path of the browser can be given in the
// environment variable CHROME, and that of Godot in GODOT. Pictures of a failure
// go to build/browser_test. Add "versions" or "vr" to run only that part. VR is tested with an imitation of a headset.

import { spawn } from 'node:child_process';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';

const PROJECT = path.resolve(import.meta.dirname, '..');
const SITE = path.join(PROJECT, 'build/web');
const HEADSET = fs.readFileSync(path.join(PROJECT, 'tests/fake_headset.js'), 'utf8');
const PICTURES = path.join(PROJECT, 'build/browser_test');
const MODEL = path.join(PROJECT, 'tests/character.glb');
const RIGGED_MODEL = path.join(PROJECT, 'example/character.glb');
// GitHub hosts the page in a folder too.
const FOLDER = '/Rigstep/';
// The machines of GitHub have no graphics card, so drawing is slow there.
const PATIENCE = 120_000;
// The middle of the buttons in the toolbar. Godot draws them itself, so the page
// does not know where they are. Change these when the toolbar changes.
const BUTTONS = { import: [33, 15], addSkeleton: [262, 15], computeWeights: [787, 15], export: [1225, 15], openVr: [1227, 704] };
// Those under the toolbar during a test pose, and in the Add Skeleton window.
const TEST_BUTTONS = { testPose: [1089, 15], testAnimation: [181, 46], animationFromFile: [181, 79] };
const SKELETON_BUTTONS = { template: [640, 290], fromFile: [500, 374], chooseFile: [490, 326], add: [554, 420] };
// The buttons on the page for the headset.
const PAGE_BUTTONS = { showInRoom: [640, 395], showInVr: [640, 523] };
const BROWSERS = [
	process.env.CHROME,
	'/usr/bin/google-chrome',
	'/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
	'C:/Program Files/Google/Chrome/Application/chrome.exe',
	'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe',
];
const TYPES = { '.html': 'text/html', '.js': 'text/javascript', '.wasm': 'application/wasm', '.json': 'application/json', '.png': 'image/png' };

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

let failures = 0;

function check(isOk, what) {
	console.log(`${isOk ? 'ok  ' : 'FAIL'}  ${what}`);
	failures += isOk ? 0 : 1;
}

async function waitFor(what, isDone) {
	const end = Date.now() + PATIENCE;
	while (Date.now() < end) {
		const result = await isDone();
		if (result) {
			return result;
		}
		await sleep(100);
	}
	throw new Error(`Waited too long for ${what}`);
}

// Sends no special headers, just like GitHub Pages.
function serve() {
	const server = http.createServer((request, response) => {
		let name = decodeURIComponent(new URL(request.url, 'http://localhost').pathname);
		name = name.endsWith('/') ? `${name}index.html` : name;
		const file = path.join(SITE, name.slice(FOLDER.length));
		if (!name.startsWith(FOLDER) || !file.startsWith(SITE) || !fs.existsSync(file)) {
			response.writeHead(404).end();
			return;
		}
		response.writeHead(200, { 'Content-Type': TYPES[path.extname(file)] ?? 'application/octet-stream' });
		fs.createReadStream(file).pipe(response);
	});
	return new Promise((resolve) => server.listen(0, '127.0.0.1', () => resolve(server)));
}

// One browser window with an empty profile, controlled with the DevTools protocol.
class Page {
	static async open() {
		const page = new Page();
		page.folder = fs.mkdtempSync(path.join(os.tmpdir(), 'rigstep-browser-'));
		page.downloads = path.join(page.folder, 'downloads');
		page.messages = [];
		page.answers = new Map();
		page.lastId = 0;
		const program = BROWSERS.find((file) => file && fs.existsSync(file));
		if (!program) {
			throw new Error('There is no Chrome or Edge. Set CHROME to its path.');
		}
		page.process = spawn(program, [
			'--headless=new', '--remote-debugging-port=0', `--user-data-dir=${path.join(page.folder, 'profile')}`,
			'--no-first-run', '--ignore-certificate-errors', '--enable-unsafe-swiftshader', '--window-size=1280,800', 'about:blank',
		], { stdio: 'ignore' });
		page.exit = new Promise((resolve) => page.process.once('exit', resolve));
		const portFile = path.join(page.folder, 'profile/DevToolsActivePort');
		const port = await waitFor('the browser', () => fs.existsSync(portFile) && fs.readFileSync(portFile, 'utf8').split('\n')[0]);
		const target = await waitFor('its window', async () => {
			const targets = await (await fetch(`http://127.0.0.1:${port}/json`)).json();
			return targets.find((entry) => entry.type === 'page');
		});
		page.socket = new WebSocket(target.webSocketDebuggerUrl);
		page.socket.onmessage = (event) => page.receive(JSON.parse(event.data));
		await new Promise((resolve, reject) => {
			page.socket.onopen = resolve;
			page.socket.onerror = reject;
		});
		await page.send('Runtime.enable');
		await page.send('Page.enable');
		await page.send('Page.setInterceptFileChooserDialog', { enabled: true });
		await page.send('Browser.setDownloadBehavior', { behavior: 'allow', downloadPath: page.downloads });
		// The same size everywhere, so the buttons are where the test expects them.
		await page.send('Emulation.setDeviceMetricsOverride', { width: 1280, height: 720, deviceScaleFactor: 1, mobile: false });
		return page;
	}

	receive(message) {
		if (message.id) {
			const { resolve, reject } = this.answers.get(message.id);
			this.answers.delete(message.id);
			if (message.error) {
				reject(new Error(message.error.message));
			} else {
				resolve(message.result);
			}
		} else if (message.method === 'Page.fileChooserOpened') {
			this.chooser = message.params;
		} else if (message.method === 'Runtime.consoleAPICalled') {
			this.messages.push(`${message.params.type}: ${message.params.args.map((part) => part.value ?? part.description).join(' ')}`);
		} else if (message.method === 'Runtime.exceptionThrown') {
			this.messages.push(`error: ${message.params.exceptionDetails.exception?.description}`);
		}
	}

	send(method, params = {}) {
		this.lastId += 1;
		const id = this.lastId;
		return new Promise((resolve, reject) => {
			this.answers.set(id, { resolve, reject });
			this.socket.send(JSON.stringify({ id, method, params }));
		});
	}

	async evaluate(expression) {
		return (await this.send('Runtime.evaluate', { expression, returnByValue: true, awaitPromise: true })).result.value;
	}

	getStatus() {
		return this.evaluate("document.getElementById('canvas')?.getAttribute('aria-label') ?? ''");
	}

	async waitForStatus(text) {
		let status = '';
		try {
			await waitFor(text, async () => {
				status = await this.getStatus().catch(() => ''); // The page can be loading.
				return status?.includes(text);
			});
		} catch {
			throw new Error(`Waited too long for "${text}". The status bar says "${status}".`);
		}
	}

	async click([x, y]) {
		await this.send('Input.dispatchMouseEvent', { type: 'mouseMoved', x, y });
		await sleep(300);
		await this.send('Input.dispatchMouseEvent', { type: 'mousePressed', x, y, button: 'left', clickCount: 1 });
		await sleep(300);
		await this.send('Input.dispatchMouseEvent', { type: 'mouseReleased', x, y, button: 'left', clickCount: 1 });
	}

	// Presses the button of a dialog that has the focus.
	async accept() {
		await sleep(2000); // Nothing on the page tells when a dialog is open.
		const key = { key: 'Enter', code: 'Enter', windowsVirtualKeyCode: 13 };
		await this.send('Input.dispatchKeyEvent', { type: 'keyDown', ...key });
		await sleep(300);
		await this.send('Input.dispatchKeyEvent', { type: 'keyUp', ...key });
	}

	// Clicks a button that lets the user pick a file, and picks one.
	async pick(button, file) {
		this.chooser = null;
		await this.click(button);
		const chooser = await waitFor('the window to pick files', () => this.chooser);
		await this.send('DOM.setFileInputFiles', { files: [file], backendNodeId: chooser.backendNodeId });
	}

	// Clicks that open a list or window, which needs a moment to show.
	async open(...buttons) {
		for (const button of buttons) {
			await this.click(button);
			await sleep(2000);
		}
	}

	async import(file) {
		await this.pick(BUTTONS.import, file);
		await this.waitForStatus(`Imported ${path.basename(file)}`);
	}

	async export(name) {
		const file = path.join(this.downloads, name);
		await this.click(BUTTONS.export);
		await this.waitForStatus(`Exported ${name}`);
		// The browser gives the file its name when it is complete.
		await waitFor(`the download of ${name}`, () => fs.existsSync(file) && fs.statSync(file).size > 0);
		const data = fs.readFileSync(file);
		fs.rmSync(file);
		return data;
	}

	// A page that is not drawn has only one color.
	async countColors() {
		const { data } = await this.send('Page.captureScreenshot');
		return this.evaluate(`(async () => {
			const image = await createImageBitmap(await (await fetch('data:image/png;base64,${data}')).blob());
			const context = new OffscreenCanvas(image.width, image.height).getContext('2d');
			context.drawImage(image, 0, 0);
			return new Set(new Uint32Array(context.getImageData(0, 0, image.width, image.height).data.buffer)).size;
		})()`);
	}

	async takePicture(name) {
		const { data } = await this.send('Page.captureScreenshot');
		fs.mkdirSync(PICTURES, { recursive: true });
		fs.writeFileSync(path.join(PICTURES, `${name}.png`), Buffer.from(data, 'base64'));
	}

	async close() {
		this.socket?.close();
		this.process.kill();
		await this.exit;
		fs.rmSync(this.folder, { recursive: true, force: true, maxRetries: 20, retryDelay: 250 });
	}
}

function checkFile(data, what, bones, images) {
	const isWhole = data.toString('latin1', 0, 4) === 'glTF' && data.readUInt32LE(8) === data.length;
	check(isWhole, `${what}: the exported file is complete`);
	if (!isWhole) {
		return;
	}
	const json = JSON.parse(data.toString('utf8', 20, 20 + data.readUInt32LE(12)));
	check(json.skins?.[0]?.joints.length === bones, `${what}: it has all ${bones} bones`);
	const parts = json.meshes.flatMap((mesh) => mesh.primitives);
	check(parts.length > 0 && parts.every(({ attributes }) => 'JOINTS_0' in attributes && 'WEIGHTS_0' in attributes), `${what}: it has weights`);
	check((json.images?.length ?? 0) === images, `${what}: it has ${images} pictures`);
}

function checkErrors(page, what) {
	// Godot sends its warnings as errors, in two parts.
	const errors = page.messages.filter((message, i, all) => message.startsWith('error') && !message.includes('WARNING:') && !all[i - 1]?.includes('WARNING:'));
	check(errors.length === 0, `${what}: there are no errors`);
	errors.slice(0, 10).forEach((message) => console.log(`      ${message}`));
}

async function fail(page, what, error) {
	check(false, `${what}: ${error.message}`);
	page.messages.slice(-10).forEach((message) => console.log(`      ${message}`));
	await page.takePicture(what.replaceAll(' ', '_')).catch(() => {});
}

async function checkVersion(address, isBasic) {
	const what = isBasic ? 'basic version' : 'normal version';
	const page = await Page.open();
	try {
		if (isBasic) {
			// Like a private window that does not allow service workers.
			await page.send('Page.addScriptToEvaluateOnNewDocument', { source: "navigator.serviceWorker.register = () => Promise.reject(new Error('blocked'))" });
		}
		await page.send('Page.navigate', { url: address });
		await page.waitForStatus('Import a glTF or GLB model');
		const place = await page.evaluate('location.pathname');
		check(place === (isBasic ? `${FOLDER}basic/` : FOLDER), `${what}: it opens`);
		check(await page.evaluate('crossOriginIsolated') === !isBasic, `${what}: it uses ${isBasic ? 'one core' : 'all cores'}`);

		await page.import(MODEL);
		check(true, `${what}: a model can be imported`);
		await page.click(BUTTONS.addSkeleton);
		await page.accept();
		await page.waitForStatus('Drag the joints onto the model');
		await page.click(BUTTONS.computeWeights);
		await page.waitForStatus('Weights are ready');
		check(true, `${what}: it gets a skeleton and weights`);
		checkFile(await page.export('character_rigged.glb'), what, 56, 0);

		await page.open(TEST_BUTTONS.testPose, TEST_BUTTONS.testAnimation);
		await page.pick(TEST_BUTTONS.animationFromFile, RIGGED_MODEL);
		await page.waitForStatus('it has no animation of a skeleton');
		check(true, `${what}: a file with animations can be picked`);
		await page.open(BUTTONS.addSkeleton, SKELETON_BUTTONS.template, SKELETON_BUTTONS.fromFile);
		await page.pick(SKELETON_BUTTONS.chooseFile, RIGGED_MODEL);
		await sleep(5000); // Nothing on the page tells when the file is read.
		await page.click(SKELETON_BUTTONS.add);
		await page.waitForStatus('Drag the joints onto the model');
		await page.click(BUTTONS.computeWeights);
		await page.waitForStatus('Weights are ready');
		checkFile(await page.export('character_rigged.glb'), `${what}, a skeleton from a file`, RIGGED_BONES, 0);

		await page.import(RIGGED_MODEL);
		await page.accept();
		await page.waitForStatus('Using the skeleton of the model');
		checkFile(await page.export('character_rigged.glb'), `${what}, a finished model`, RIGGED_BONES, RIGGED_IMAGES);

		checkErrors(page, what);
	} catch (error) {
		await fail(page, what, error);
	} finally {
		await page.close();
	}
}

// What both eyes of the imitated headset see.
async function look(page, what, showsRoom) {
	const eyes = await page.evaluate('fakeHeadset.look()');
	fs.mkdirSync(PICTURES, { recursive: true });
	fs.writeFileSync(path.join(PICTURES, `${what.replaceAll(/[^a-z]+/g, '_')}.png`), Buffer.from(eyes.picture.split(',')[1], 'base64'));
	check(eyes.colors.every((count) => count > 50), `${what}: both eyes see the model`);
	check(eyes.difference > 100, `${what}: with depth`);
	check(eyes.corners.every((alpha) => (alpha === 0) === showsRoom), `${what}: ${showsRoom ? 'the room is around it' : 'the room is hidden'}`);
	return eyes;
}

// VR in the normal page, which never shows the room.
async function checkVr(address) {
	const what = 'vr in the browser version';
	const page = await Page.open();
	try {
		await page.send('Page.addScriptToEvaluateOnNewDocument', { source: HEADSET });
		await page.send('Page.navigate', { url: address });
		await page.waitForStatus('Import a glTF or GLB model');
		await page.import(MODEL);
		await page.click(BUTTONS.openVr);
		await waitFor('the headset', () => page.evaluate('fakeHeadset.mode'));
		check(await page.evaluate('fakeHeadset.mode') === 'immersive-vr', `${what}: it starts`);
		await sleep(1500);
		const before = await look(page, what, false);
		await page.evaluate('fakeHeadset.press(1, 1, true)');
		await sleep(500);
		await page.evaluate('fakeHeadset.move(1, 0.4, 0.3, 0)');
		await sleep(500);
		const after = await page.evaluate('fakeHeadset.look()');
		check(before.hash !== after.hash, `${what}: a controller moves the model`);
		await page.evaluate('fakeHeadset.stop()');
		await page.waitForStatus('Welcome back from VR');
		await sleep(500);
		check(await page.countColors() > 100, `${what}: the page is visible again afterwards`);
		await page.click(BUTTONS.addSkeleton);
		await page.accept();
		await page.waitForStatus('Drag the joints onto the model');
		checkErrors(page, what);
	} catch (error) {
		await fail(page, what, error);
	} finally {
		await page.close();
	}
}

// The page that the desktop app offers to a headset.
async function checkHeadsetPage() {
	const what = 'page for the headset';
	const godot = spawn(process.env.GODOT ?? 'godot', ['--headless', '--path', PROJECT, '-s', 'tests/serve_headset.gd']);
	let output = '';
	godot.stdout.on('data', (data) => {
		output += data;
	});
	godot.on('error', (error) => {
		output += `ERROR ${error.message}`;
	});
	const page = await Page.open();
	try {
		await page.send('Page.addScriptToEvaluateOnNewDocument', { source: HEADSET });
		const url = await waitFor('the web server', () => {
			if (output.includes('ERROR')) {
				throw new Error(output);
			}
			return output.match(/https:\S+/)?.[0];
		});
		const wrong = await page.send('Page.navigate', { url: url.replace(/[a-z]+\/$/, 'wrong/') });
		check(wrong.errorText !== undefined, `${what}: a wrong address gives nothing`);
		await page.send('Page.navigate', { url });
		await waitFor('the model', () => output.includes('model sent'));
		await sleep(4000);
		for (const [button, mode, showsRoom] of [['showInRoom', 'immersive-ar', true], ['showInVr', 'immersive-vr', false]]) {
			await page.click(PAGE_BUTTONS[button]);
			await waitFor(mode, async () => await page.evaluate('fakeHeadset.mode') === mode);
			await sleep(1500);
			await look(page, `${what}, ${mode}`, showsRoom);
			await page.evaluate('fakeHeadset.stop()');
			await sleep(1500);
			check(await page.countColors() > 5, `${what}, ${mode}: the page is visible again afterwards`);
		}
		checkErrors(page, what);
	} catch (error) {
		await fail(page, what, error);
	} finally {
		godot.kill();
		await page.close();
	}
}

function readModel(file) {
	const data = fs.readFileSync(file);
	return JSON.parse(data.toString('utf8', 20, 20 + data.readUInt32LE(12)));
}

const rigged = readModel(RIGGED_MODEL);
const RIGGED_BONES = rigged.skins[0].joints.length;
const RIGGED_IMAGES = rigged.images.length;

const server = await serve();
const address = `http://127.0.0.1:${server.address().port}${FOLDER}`;
const isWanted = (name) => process.argv.length < 3 || process.argv.includes(name);
if (isWanted('versions')) {
	await Promise.all([checkVersion(address, false), checkVersion(address, true)]);
}
if (isWanted('vr')) {
	await Promise.all([checkVr(address), checkHeadsetPage()]);
}
server.closeAllConnections();
server.close();
console.log(failures ? `FAILED: ${failures}` : 'All tests passed.');
process.exitCode = failures ? 1 : 0;
