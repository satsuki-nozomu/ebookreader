// Source-level guards for the existing Reader gesture wiring. Device gesture
// arbitration and animation smoothness still require a phone run.
const fs = require('fs');
const path = require('path');
const assert = require('assert');
const root = path.resolve(__dirname, '..');
const read = (rel) => fs.readFileSync(path.join(root, 'entry/src/main/ets', rel), 'utf8');
const reader = read('pages/Reader.ets');
const util = read('common/Util.ets');
const app = read('services/AppService.ets');
const checks = [];
const ok = (name) => checks.push(name);

assert.ok(reader.includes('PanGesture({ fingers: 1, distance: 18 })'));
assert.ok(reader.includes('.onActionUpdate((event: GestureEvent) => {\n          this.onReadingSwipeUpdate(event);'));
assert.ok(reader.includes('.onActionCancel(() => {\n          this.resetReadingPan();'));
ok('existing pan gesture uses a touch slop, direction updates and state reset on cancel');

const axis = reader.slice(reader.indexOf('private classifyReadingPan'), reader.indexOf('private onReadingSwipeUpdate'));
assert.ok(axis.includes("this.panAxis = 'horizontal'") && axis.includes("this.panAxis = 'vertical'"));
assert.ok(axis.includes('absDx >= absDy * SWIPE_AXIS_DEBOUNCE') && axis.includes('absDy >= absDx * SWIPE_AXIS_DEBOUNCE'));
assert.ok(axis.includes('if (this.panAxis.length > 0)'));
ok('diagonal swipes lock to their first dominant axis');

const tap = reader.slice(reader.indexOf('private handleReadingTapAt'), reader.indexOf('private isReadingInteractionBlocked'));
assert.ok(tap.includes('if (x < this.viewWidth / 3) {\n      this.prevPage();'));
assert.ok(tap.includes('if (x > this.viewWidth * 2 / 3) {\n      this.nextPage();'));
assert.ok(tap.includes('this.barsVisible = !this.barsVisible;'));
assert.ok(tap.includes('READING_TAP_DEBOUNCE_MS') && tap.includes('this.lastPageTurnAt < 350'));
assert.ok(tap.includes('this.isSystemEdge(x)'));
assert.ok(tap.includes('this.lastTouchMoveAt < TAP_MOVE_GRACE_MS'));
assert.ok(reader.includes('const TAP_TOUCH_SLOP_VP: number = 8;'));
assert.ok(reader.includes('TouchType.Move || event.type === TouchType.Up'));
ok('outer taps turn pages, middle taps toggle menus and duplicate callbacks are debounced');

const pan = reader.slice(reader.indexOf('private handleReadingPan'), reader.indexOf('private applyJump'));
assert.ok(!pan.includes('startsLeft') && !pan.includes('startsRight') && !pan.includes('3 / 8'));
assert.ok(pan.includes('if (this.selBlockIndex >= 0) {\n      //') && !pan.includes('this.clearTextSelection();'));
assert.ok(pan.includes('Math.abs(event.velocityX) >= 700') && pan.includes('quickFlick'));
assert.ok(pan.includes("this.panAxis === 'horizontal'") && pan.includes("this.panAxis !== 'vertical'"));
ok('page swipes work from anywhere except reserved edges, with a fast-flick path and no selection clearing');

const slide = reader.slice(reader.indexOf("} else if (animation === 'slide')"), reader.indexOf('  private goChapter'));
assert.ok(slide.includes('this.pageOffsetX = direction * this.viewWidth;'));
assert.ok(slide.includes('duration: PAGE_SLIDE_DURATION_MS'));
assert.ok(reader.includes('const PAGE_SLIDE_DURATION_MS: number = 200;'));
assert.ok(slide.indexOf('this.persistProgress();') < slide.indexOf("animation === 'slide'"));
ok('200ms full-width slide enters from the requested side after page state and progress commit');

assert.ok(app.includes("pageAnimation: 'slide'"));
assert.ok(util.includes("return '平移';"));
assert.ok(app.includes("base.settings.reader.pageAnimation === 'none'") &&
  app.includes("base.settings.reader.pageAnimation = 'slide'"));
ok('new readers default to the translation animation');
console.log(JSON.stringify({ passed: checks.length, checks }));
