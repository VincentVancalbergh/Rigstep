// Acts like a VR headset towards a web page, as far as Godot needs. The eyes are
// 1.6 m above the floor, and the controllers in front of the body.
(() => {
	const SIZE = 512;
	const EYES = 0.064;

	let session = null;
	let layer = null;
	let pictures = [];
	let gl = null;
	let looking = null;

	const place = (x, y, z) => ({ transform: { matrix: new Float32Array([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, x, y, z, 1]) } });
	const projection = new Float32Array([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, -1, -1, 0, 0, -0.1, 0]);
	const hands = ['left', 'right'].map((handedness, index) => {
		const at = [index ? 0.2 : -0.2, 1.2, -0.4];
		return {
			handedness,
			at,
			targetRayMode: 'tracked-pointer',
			targetRaySpace: { at },
			gripSpace: { at },
			gamepad: { mapping: 'xr-standard', buttons: Array.from({ length: 6 }, () => ({ value: 0 })), axes: [0, 0, 0, 0] },
		};
	});

	const frame = {
		getViewerPose: () => ({
			...place(0, 1.6, 0),
			views: [-0.5, 0.5].map((side) => ({ ...place(side * EYES, 1.6, 0), projectionMatrix: projection })),
		}),
		getPose: (space) => place(...space.at),
	};

	class Session extends EventTarget {
		constructor(mode) {
			super();
			this.mode = mode;
			this.environmentBlendMode = mode === 'immersive-ar' ? 'alpha-blend' : 'opaque';
			this.visibilityState = 'visible';
			this.enabledFeatures = ['local-floor'];
		}

		updateRenderState() {}

		async requestReferenceSpace() {
			setTimeout(() => this.dispatchEvent(Object.assign(new Event('inputsourceschange'), { added: hands, removed: [] })), 100);
			return {};
		}

		requestAnimationFrame(callback) {
			window.requestAnimationFrame((time) => {
				if (session !== this) {
					return;
				}
				pictures.push(pictures.shift());
				[layer] = pictures;
				callback(time, frame);
				if (looking) {
					looking(read());
					looking = null;
				}
			});
		}

		async end() {
			if (session === this) {
				session = null;
				this.dispatchEvent(new Event('end'));
			}
		}
	}

	function createTexture(format) {
		const before = gl.getParameter(gl.TEXTURE_BINDING_2D_ARRAY);
		const texture = gl.createTexture();
		gl.bindTexture(gl.TEXTURE_2D_ARRAY, texture);
		gl.texStorage3D(gl.TEXTURE_2D_ARRAY, 1, format, SIZE, SIZE, 2);
		gl.bindTexture(gl.TEXTURE_2D_ARRAY, before);
		return texture;
	}

	window.XRWebGLBinding = class {
		constructor(_session, context) {
			gl = context;
		}

		createProjectionLayer({ depthFormat }) {
			// A new picture is drawn while the headset still shows the one before.
			pictures = [1, 2, 3].map(() => ({
				colorTexture: createTexture(gl.RGBA8),
				depthStencilTexture: createTexture(depthFormat),
				viewport: { x: 0, y: 0, width: SIZE, height: SIZE },
			}));
			[layer] = pictures;
			return {};
		}

		getViewSubImage() {
			return layer;
		}
	};
	WebGL2RenderingContext.prototype.makeXRCompatible = async () => {};

	Object.defineProperty(navigator, 'xr', {
		value: {
			isSessionSupported: async () => true,
			requestSession: async (mode) => {
				if (!navigator.userActivation.isActive) {
					throw new Error('Only right after a click');
				}
				session = new Session(mode);
				return session;
			},
		},
	});

	// The pixels of both eyes, next to each other in a picture.
	function read() {
		const before = gl.getParameter(gl.READ_FRAMEBUFFER_BINDING);
		const buffer = gl.createFramebuffer();
		gl.bindFramebuffer(gl.READ_FRAMEBUFFER, buffer);
		const eyes = [0, 1].map((eye) => {
			const pixels = new Uint8Array(SIZE * SIZE * 4);
			gl.framebufferTextureLayer(gl.READ_FRAMEBUFFER, gl.COLOR_ATTACHMENT0, layer.colorTexture, 0, eye);
			gl.readPixels(0, 0, SIZE, SIZE, gl.RGBA, gl.UNSIGNED_BYTE, pixels);
			return pixels;
		});
		gl.bindFramebuffer(gl.READ_FRAMEBUFFER, before);
		gl.deleteFramebuffer(buffer);
		const canvas = Object.assign(document.createElement('canvas'), { width: SIZE * 2, height: SIZE });
		const context = canvas.getContext('2d');
		let difference = 0;
		let hash = 0;
		const colors = eyes.map((pixels, eye) => {
			const image = context.createImageData(SIZE, SIZE);
			const found = new Set();
			for (let i = 0; i < pixels.length; i += 4) {
				const [r, g, b, a] = pixels.subarray(i, i + 4);
				if (a) {
					found.add((r << 16) | (g << 8) | b);
				}
				difference += eye && Math.abs(g - eyes[0][i + 1]) > 8 ? 1 : 0;
				hash = (hash * 31 + g) | 0;
				// The first row is at the bottom.
				image.data.set([r, g, b, a], (SIZE - 1 - Math.floor(i / 4 / SIZE)) * SIZE * 4 + (i % (SIZE * 4)));
			}
			context.putImageData(image, eye * SIZE, 0);
			return found.size;
		});
		const last = SIZE * SIZE * 4 - 1;
		return { colors, difference, hash, corners: [eyes[0][last], eyes[1][last]], picture: canvas.toDataURL() };
	}

	window.fakeHeadset = {
		get mode() {
			return session?.mode ?? '';
		},
		look: () => new Promise((resolve) => {
			looking = resolve;
		}),
		press: (hand, button, isDown) => {
			hands[hand].gamepad.buttons[button].value = isDown ? 1 : 0;
		},
		move: (hand, x, y, z) => {
			[x, y, z].forEach((value, i) => {
				hands[hand].at[i] += value;
			});
		},
		stop: () => session.end(),
	};
})();
