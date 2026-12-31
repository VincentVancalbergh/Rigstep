// Uses the browser version like a user would, in a real Chrome or Edge:
// node tests/test_browser.mjs
//
// Export both browser presets first. The path of the browser can be given in the
// environment variable CHROME. Pictures of a failure go to build/browser_test.

import { spawn } from 'node:child_process';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';

const PROJECT = path.resolve(import.meta.dirname, '..');
const SITE = path.join(PROJECT, 'build/web');
const PICTURES = path.join(PROJECT, 'build/browser_test');
const MODEL = path.join(PROJECT, 'tests/character.glb');
const RIGGED_MODEL = path.join(PROJECT, 'example/character.glb');
// GitHub hosts the page in a folder too.
const FOLDER = '/Rigstep/';
// The machines of GitHub have no graphics card, so drawing is slow there.
const PATIENCE = 120_000;
// The middle of the buttons in the toolbar. Godot draws them itself, so the page
// does not know where they are. Change these when the toolbar changes.
const BUTTONS = { import: [33, 15], addSkeleton: [262, 15], computeWeights: [787, 15], export: [1225, 15] };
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
			'--no-first-run', '--enable-unsafe-swiftshader', '--window-size=1280,800', 'about:blank',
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
		return (await this.send('Runtime.evaluate', { expression, returnByValue: true })).result.value;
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

	async import(file) {
		this.chooser = null;
		await this.click(BUTTONS.import);
		const chooser = await waitFor('the window to pick files', () => this.chooser);
		await this.send('DOM.setFileInputFiles', { files: [file], backendNodeId: chooser.backendNodeId });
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

		await page.import(RIGGED_MODEL);
		await page.accept();
		await page.waitForStatus('Using the skeleton of the model');
		checkFile(await page.export('character_rigged.glb'), `${what}, a finished model`, RIGGED_BONES, RIGGED_IMAGES);

		const errors = page.messages.filter((message) => message.startsWith('error'));
		check(errors.length === 0, `${what}: there are no errors`);
		errors.slice(0, 10).forEach((message) => console.log(`      ${message}`));
	} catch (error) {
		check(false, `${what}: ${error.message}`);
		page.messages.slice(-10).forEach((message) => console.log(`      ${message}`));
		await page.takePicture(isBasic ? 'basic' : 'normal').catch(() => {});
	} finally {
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
await Promise.all([checkVersion(address, false), checkVersion(address, true)]);
server.closeAllConnections();
server.close();
console.log(failures ? `FAILED: ${failures}` : 'All tests passed.');
process.exitCode = failures ? 1 : 0;
