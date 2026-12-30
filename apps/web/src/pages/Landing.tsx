import { useEffect, useRef, useState, type ReactNode } from 'react';
import { Link } from 'react-router-dom';
import { ArrowRight, ArrowUpRight, Github, Menu, Pause, Play, X } from 'lucide-react';
import { useAuth } from '../features/auth/Auth';
import { DEMO_REPO, LIVE_REPO } from '../features/delivery/types';
import { Brand } from '../components/ui';
import { FILM_LENGTH, LandingFilm, type FilmHandle } from './LandingFilm';

const LIVE = `/r/${LIVE_REPO}/delivery`;
const DEMO = `/r/${DEMO_REPO}/delivery`;
const LIVE_RUN = `/r/${LIVE_REPO}/runs/43467678047`;
const SOURCE = 'https://github.com/ShravanJanwade/CodeLens';

/**
 * The front page, built from the taste kit's deal for a developer tool:
 * the collage hero (the run page on a lit ground, cut by its frame, with
 * the result as a small card over its corner), a centred bar, the film with
 * its chapters, the delivery page at full size, one band of measured figures
 * that roll in like an odometer, a type-led close and a statement footer.
 * Every figure on it is measured by code in the repository.
 */
export default function Landing() {
  const auth = useAuth();
  const signedIn = Boolean(auth.data?.data.user);
  const film = useRef<FilmHandle>(null);

  // A shared link to a section, such as /#film, arrives before the page has drawn it.
  useEffect(() => {
    if (window.location.hash) document.getElementById(window.location.hash.slice(1))?.scrollIntoView();
  }, []);

  return (
    <div className="lp">
      <LandingNav signedIn={signedIn} />
      <main>
        <Hero onWatch={() => film.current?.watch()} />
        <LandingFilm ref={film} />
        <DeliveryFrame />
        <Questions />
        <Proof />
        <Act />
        <Close signedIn={signedIn} />
      </main>
      <StatementFooter />
    </div>
  );
}

/* ---------- the bar: links on the page axis ---------- */

function LandingNav({ signedIn }: { signedIn: boolean }) {
  const [stuck, setStuck] = useState(false);
  const [sheet, setSheet] = useState(false);

  useEffect(() => {
    const onScroll = () => setStuck(window.scrollY > 8);
    onScroll();
    window.addEventListener('scroll', onScroll, { passive: true });
    return () => window.removeEventListener('scroll', onScroll);
  }, []);

  useEffect(() => {
    document.body.style.overflow = sheet ? 'hidden' : '';
    if (!sheet) return;
    const onKey = (event: KeyboardEvent) => {
      if (event.key === 'Escape') setSheet(false);
    };
    document.addEventListener('keydown', onKey);
    return () => {
      document.removeEventListener('keydown', onKey);
      document.body.style.overflow = '';
    };
  }, [sheet]);

  const links = (
    <>
      <a href="#product">Product</a>
      <a href="#act">Actions</a>
      <Link to="/benchmark">Accuracy</Link>
      <Link to="/documentation">Docs</Link>
    </>
  );

  return (
    <header className={`lp-nav ${stuck || sheet ? 'is-stuck' : ''}`}>
      <div className="lp-wrap lp-nav-inner">
        <Brand />
        <nav className="lp-nav-links" aria-label="Sections">
          {links}
        </nav>
        <div className="lp-nav-actions">
          <a className="lp-icon" href={SOURCE} target="_blank" rel="noreferrer" aria-label="Source on GitHub">
            <Github size={17} strokeWidth={1.75} />
          </a>
          <Link className="lp-nav-signin" to={signedIn ? '/repositories' : '/login'}>
            {signedIn ? 'Workspace' : 'Sign in'}
          </Link>
          <Link className="lp-btn lp-btn-primary lp-btn-sm" to={LIVE}>
            See the live repository <ArrowRight size={15} aria-hidden />
          </Link>
          <button
            type="button"
            className="lp-burger"
            aria-expanded={sheet}
            aria-controls="lp-sheet"
            aria-label={sheet ? 'Close the menu' : 'Open the menu'}
            onClick={() => setSheet((open) => !open)}
          >
            {sheet ? <X size={20} strokeWidth={1.75} /> : <Menu size={20} strokeWidth={1.75} />}
          </button>
        </div>
      </div>
      {sheet && (
        <div id="lp-sheet" className="lp-sheet" onClick={() => setSheet(false)}>
          <nav className="lp-wrap" aria-label="Menu">
            {links}
            <Link to={signedIn ? '/repositories' : '/login'}>{signedIn ? 'Workspace' : 'Sign in'}</Link>
            <Link className="lp-btn lp-btn-primary lp-btn-lg" to={LIVE}>
              See the live repository <ArrowRight size={16} aria-hidden />
            </Link>
          </nav>
        </div>
      )}
    </header>
  );
}

/* ---------- hero: the collage ---------- */

function Hero({ onWatch }: { onWatch: () => void }) {
  return (
    <section className="lp-hero" aria-labelledby="lp-hero-title">
      <div className="lp-wrap lp-hero-grid">
        <div className="lp-hero-copy">
          <h1 id="lp-hero-title">Root-cause analysis for GitHub Actions</h1>
          <p className="lp-lede">
            CodeLens reads a failed run, its history and its deploy topology, names the cause, and puts the
            next step one click away.
          </p>
          <div className="lp-cta">
            <Link className="lp-btn lp-btn-primary lp-btn-lg" to={LIVE}>
              See the live repository <ArrowRight size={16} aria-hidden />
            </Link>
            <a
              className="lp-btn lp-btn-quiet lp-btn-lg"
              href="#film"
              onClick={(event) => {
                // A new tab or window still gets the plain link to the section.
                if (event.metaKey || event.ctrlKey || event.shiftKey) return;
                event.preventDefault();
                onWatch();
              }}
            >
              <Play size={15} aria-hidden /> Watch the film <span className="lp-btn-note">{FILM_LENGTH}</span>
            </a>
          </div>
          <p className="lp-proofline">95.8% root-cause accuracy on 240 labelled failures</p>
        </div>
        <div className="lp-art" aria-hidden>
          <RunWindow />
          <ResultCard />
        </div>
      </div>
    </section>
  );
}

const JOBS: { name: string; time: string; state: 'pass' | 'fail' }[] = [
  { name: 'Lint, typecheck and unit tests', time: '16s', state: 'pass' },
  { name: 'Integration tests', time: '11s', state: 'pass' },
  { name: 'Deploy staging', time: '24s', state: 'pass' },
  { name: 'Deploy production-us', time: '31s', state: 'pass' },
  { name: 'Deploy production-ca', time: '27s', state: 'pass' },
  { name: 'Deploy production-eu', time: '22s', state: 'fail' },
];

function StateDot({ state }: { state: 'pass' | 'fail' | 'wait' | 'run' }) {
  return <i className={`lp-state lp-state-${state}`} />;
}

/** The run page, cut by the frame's right and bottom edges. */
export function RunWindow() {
  return (
    <div className="lp-window">
      <div className="lp-window-bar">
        <span>
          northwind-commerce <i>/</i> Delivery <i>/</i> <b>Deploy #7</b>
        </span>
      </div>
      <div className="lp-window-head">
        <StateDot state="fail" />
        <div>
          <strong>Give the JSON catalog its own cache lifetime</strong>
          <span>main · 275dfa0 · 1m 34s</span>
        </div>
      </div>
      <div className="lp-window-body">
        <ol className="lp-jobs">
          {JOBS.map((job) => (
            <li key={job.name} className={job.state === 'fail' ? 'is-fail' : undefined}>
              <StateDot state={job.state} />
              <span>{job.name}</span>
              <em>{job.time}</em>
            </li>
          ))}
        </ol>
        <div className="lp-dx">
          <div className="lp-dx-tag">
            <span>Config drift</span>
            <span className="lp-dx-conf">High confidence · 90%</span>
          </div>
          <h4>Environment configuration is wrong</h4>
          <p>
            production-eu failed while the same build shipped to West US 2 and Canada Central.{' '}
            <code>catalogCacheSeconds</code> is set there and missing here.
          </p>
          <p className="lp-dx-verdict">Not caused by this commit.</p>
        </div>
      </div>
    </div>
  );
}

const STEPS = [
  { label: 'Diagnosed', detail: 'config drift in production-eu' },
  { label: 'Fix proposed', detail: 'a pull request adds the missing setting' },
  { label: 'Re-run queued', detail: 'production-eu only, the build stays' },
];

/**
 * The result, over the window's lower-left corner. It shows finished first,
 * holds, then replays its three steps 0.7 s apart. It restarts when the
 * pointer enters, carries a pause control, and holds the finished state on
 * a phone or under reduced motion.
 */
export function ResultCard() {
  const [shown, setShown] = useState(STEPS.length);
  const [paused, setPaused] = useState(false);
  const host = useRef<HTMLDivElement>(null);
  const timers = useRef<number[]>([]);

  const clear = () => {
    timers.current.forEach((timer) => window.clearTimeout(timer));
    timers.current = [];
  };

  const play = () => {
    clear();
    setShown(0);
    STEPS.forEach((_, index) => {
      timers.current.push(window.setTimeout(() => setShown(index + 1), 300 + index * 700));
    });
  };

  useEffect(() => {
    const still =
      window.matchMedia?.('(prefers-reduced-motion: reduce)')?.matches === true ||
      window.matchMedia?.('(max-width: 639px)')?.matches === true;
    if (still || paused) return;
    const cycle = window.setInterval(
      () => {
        if (!document.hidden) play();
      },
      1800 + STEPS.length * 700 + 1800,
    );
    return () => {
      window.clearInterval(cycle);
      clear();
      setShown(STEPS.length);
    };
  }, [paused]);

  return (
    <div className="lp-result" ref={host} onPointerEnter={() => !paused && play()}>
      <div className="lp-result-head">
        <strong>Fixed without a revert</strong>
        <span>Deploy #7 · production-eu</span>
      </div>
      <ol>
        {STEPS.map((step, index) => (
          <li key={step.label} className={index < shown ? 'is-on' : undefined}>
            <StateDot state="pass" />
            <span>
              <b>{step.label}</b> {step.detail}
            </span>
          </li>
        ))}
      </ol>
      <button
        type="button"
        className="lp-loop-pause"
        aria-label={paused ? 'Play the result' : 'Pause the result'}
        aria-pressed={paused}
        onClick={() => setPaused((now) => !now)}
      >
        {paused ? <Play size={11} strokeWidth={2.25} /> : <Pause size={11} strokeWidth={2.25} />}
      </button>
    </div>
  );
}

/* ---------- the delivery page at full size ---------- */

const RUNS: { name: string; meta: string; state: 'pass' | 'fail' | 'wait'; on?: boolean }[] = [
  { name: 'Deploy #10', meta: 'main · waiting for approval', state: 'wait' },
  { name: 'Deploy #9', meta: 'main · 1m 41s', state: 'pass' },
  { name: 'Deploy #8', meta: 'main · 1m 38s', state: 'pass' },
  { name: 'Deploy #7', meta: 'main · production-eu failed', state: 'fail', on: true },
  { name: 'Deploy #6', meta: 'main · 1m 36s', state: 'pass' },
  { name: 'Deploy #5', meta: 'main · 1m 40s', state: 'pass' },
  { name: 'Deploy #4', meta: 'main · reverted', state: 'fail' },
  { name: 'Deploy #3', meta: 'main · 1m 52s', state: 'pass' },
  { name: 'Deploy #2', meta: 'main · 2m 04s', state: 'pass' },
  { name: 'Deploy #1', meta: 'main · 2m 11s', state: 'pass' },
];

const REGIONS: { name: string; region: string; state: 'pass' | 'fail'; note: string }[] = [
  { name: 'staging', region: 'West US 2', state: 'pass', note: 'baked 3:06, every check passing' },
  { name: 'production-us', region: 'West US 2', state: 'pass', note: 'shipped 275dfa0' },
  { name: 'production-ca', region: 'Canada Central', state: 'pass', note: 'shipped 275dfa0' },
  { name: 'production-eu', region: 'France Central', state: 'fail', note: 'catalogCacheSeconds missing' },
];

function DeliveryFrame() {
  return (
    <section className="lp-section" id="product" aria-labelledby="lp-product-title">
      <div className="lp-wrap">
        <div className="lp-frame-head">
          <h2 id="lp-product-title">
            The delivery page. <span>Every run, every region, one screen.</span>
          </h2>
          <p>
            northwind-commerce is a real monorepo that releases to three Azure regions. CodeLens reads its
            GitHub Actions history live and shows where each release stands.{' '}
            <Link className="lp-link" to={LIVE}>
              See its delivery page
            </Link>
          </p>
        </div>
        <div
          className="lp-frame"
          role="img"
          aria-label="The CodeLens delivery page for northwind-commerce: ten deploys, with Deploy 7 open showing production-eu failed while the other regions shipped"
        >
          <div className="lp-frame-bar">
            <span>
              northwind-commerce <i>/</i> <b>Delivery</b>
            </span>
            <span className="lp-frame-live">
              <StateDot state="run" /> Synced from GitHub Actions
            </span>
          </div>
          <div className="lp-frame-panes">
            <ul className="lp-frame-list">
              {RUNS.map((run) => (
                <li key={run.name} className={run.on ? 'is-on' : undefined}>
                  <StateDot state={run.state} />
                  <div>
                    <strong>{run.name}</strong>
                    <span>{run.meta}</span>
                  </div>
                </li>
              ))}
            </ul>
            <div className="lp-frame-open">
              <div className="lp-frame-title">
                <strong>Deploy #7</strong>
                <span>Give the JSON catalog its own cache lifetime</span>
              </div>
              <ol className="lp-regions">
                {REGIONS.map((env) => (
                  <li key={env.name} className={env.state === 'fail' ? 'is-fail' : undefined}>
                    <StateDot state={env.state} />
                    <div>
                      <strong>{env.name}</strong>
                      <span>{env.region}</span>
                    </div>
                    <em>{env.note}</em>
                  </li>
                ))}
              </ol>
              <div className="lp-frame-next">
                <span>Next step: add the setting to production-eu and re-run that deploy.</span>
                <div>
                  <span className="lp-fake lp-fake-primary">Fix with a pull request</span>
                  <span className="lp-fake">Re-run production-eu</span>
                </div>
              </div>
            </div>
          </div>
        </div>
      </div>
    </section>
  );
}

/* ---------- three questions, as rows ---------- */

function Questions() {
  return (
    <section className="lp-section" id="questions" aria-labelledby="lp-questions-title">
      <div className="lp-wrap">
        <div className="lp-head">
          <h2 id="lp-questions-title">Three questions every red build asks.</h2>
          <p>
            One run can&rsquo;t answer them. CodeLens reads across runs, branches and regions, and shows the
            evidence behind each answer.
          </p>
        </div>
        <div className="lp-rows">
          <Row
            title="Why is it red?"
            body="One of eight root causes, with the log lines and history behind the verdict."
          >
            <div className="lp-signals">
              <Signal label="Configuration differs from healthy peers" weight="0.66" />
              <Signal label="Failure isolated to one region" weight="0.60" />
              <Signal label="Required setting absent at runtime" weight="0.56" />
            </div>
          </Row>
          <Row
            title="Is my change to blame?"
            body="Flake history and spread across branches clear the commit, or convict it."
          >
            <div className="lp-flake">
              <span className="lp-flake-name">issues unique codes for a campaign</span>
              <div className="lp-flake-runs">
                {'ppppfpppppppfppppppfppppppppfp'.split('').map((run, index) => (
                  <i key={index} className={run === 'f' ? 'is-fail' : undefined} />
                ))}
              </div>
              <span className="lp-flake-meta">Known flake · 14% of 28 runs · 3 branches</span>
            </div>
          </Row>
          <Row
            title="What does this change touch?"
            body="The import graph walked backwards: every file, service and endpoint downstream."
          >
            <div className="lp-layers">
              <Layer label="Changed" count={1} width={10} hot />
              <Layer label="1 hop" count={12} width={78} />
              <Layer label="2 hops" count={14} width={92} />
              <Layer label="3 hops" count={5} width={34} />
            </div>
          </Row>
        </div>
      </div>
    </section>
  );
}

function Row({ title, body, children }: { title: string; body: string; children: ReactNode }) {
  return (
    <article className="lp-row">
      <div className="lp-row-text">
        <h3>{title}</h3>
        <p>{body}</p>
      </div>
      <div className="lp-row-visual" role="img" aria-label={`${title} ${body}`}>
        {children}
      </div>
    </article>
  );
}

function Signal({ label, weight }: { label: string; weight: string }) {
  return (
    <div className="lp-signal">
      <span>{label}</span>
      <i>
        <b style={{ width: `${Number(weight) * 100}%` }} />
      </i>
      <em>{weight}</em>
    </div>
  );
}

function Layer({ label, count, width, hot }: { label: string; count: number; width: number; hot?: boolean }) {
  return (
    <div className={`lp-layer${hot ? ' is-hot' : ''}`}>
      <span>{label}</span>
      <i>
        <b style={{ width: `${width}%` }} />
      </i>
      <em>{count}</em>
    </div>
  );
}

/* ---------- the measured figures: one band that rolls in once ---------- */

const FIGURES = [
  {
    value: 95.8,
    decimals: 1,
    prefix: '',
    suffix: '%',
    label: 'root-cause accuracy',
    note: '240 labelled failures',
  },
  {
    value: 88.9,
    decimals: 1,
    prefix: '',
    suffix: '%',
    label: 'on adversarial cases',
    note: 'a decoy signal in every one',
  },
  {
    value: 0.1,
    decimals: 1,
    prefix: '<',
    suffix: ' ms',
    label: 'to classify, p95',
    note: 'a pure function, no network',
  },
  {
    value: 9.6,
    decimals: 1,
    prefix: '+',
    suffix: ' pts',
    label: 'from flake history',
    note: 'measured by ablation',
  },
];

/**
 * Each figure rolls up to its value once, like an odometer, when the band
 * comes on screen. It rests on the real figure before and after, so it is
 * never read as zero; reduced motion shows the figure at once.
 */
function Rolling({
  value,
  decimals,
  prefix,
  suffix,
}: {
  value: number;
  decimals: number;
  prefix: string;
  suffix: string;
}) {
  const node = useRef<HTMLSpanElement>(null);
  const [shown, setShown] = useState(value);

  useEffect(() => {
    const element = node.current;
    const reduced = window.matchMedia?.('(prefers-reduced-motion: reduce)')?.matches === true;
    if (!element || reduced || typeof IntersectionObserver === 'undefined') return;
    let frame = 0;
    const observer = new IntersectionObserver(
      ([entry]) => {
        if (!entry.isIntersecting) return;
        observer.disconnect();
        const start = performance.now();
        const duration = 1200;
        const tick = (now: number) => {
          const t = Math.min(1, (now - start) / duration);
          const eased = 1 - Math.pow(1 - t, 4);
          setShown(value * eased);
          if (t < 1) frame = requestAnimationFrame(tick);
        };
        setShown(0);
        frame = requestAnimationFrame(tick);
      },
      { threshold: 0.6 },
    );
    observer.observe(element);
    return () => {
      observer.disconnect();
      cancelAnimationFrame(frame);
    };
  }, [value]);

  return (
    <span ref={node} className="lp-figure-value">
      {prefix}
      {shown.toFixed(decimals)}
      {suffix}
    </span>
  );
}

function Proof() {
  return (
    <section className="lp-band" aria-labelledby="lp-proof-title">
      <div className="lp-wrap">
        <div className="lp-band-head">
          <h2 id="lp-proof-title">Measured on 240 labelled failures.</h2>
          <Link className="lp-link" to="/benchmark">
            Read the benchmark
          </Link>
        </div>
        <dl className="lp-figures">
          {FIGURES.map((figure) => (
            <div key={figure.label}>
              <dt>
                <Rolling {...figure} />
              </dt>
              <dd>
                <strong>{figure.label}</strong>
                <span>{figure.note}</span>
              </dd>
            </div>
          ))}
        </dl>
      </div>
    </section>
  );
}

/* ---------- acting on it ---------- */

function Act() {
  const actions = [
    ['Re-run', 'The failed jobs, every job, or a single one.'],
    ['Roll back a region', 'Redeploy a release that ran there before, to that environment alone.'],
    ['Approve after the bake', 'Production waits for a reviewer once staging has stayed healthy.'],
    ['Fix as a pull request', 'Config drift and flaky tests, reviewed as a diff before anything opens.'],
  ];
  return (
    <section className="lp-section" id="act" aria-labelledby="lp-act-title">
      <div className="lp-wrap lp-split">
        <div>
          <div className="lp-head">
            <h2 id="lp-act-title">Then act, from the same page.</h2>
            <p>
              Every diagnosis ends in a next step. Where GitHub can take it, CodeLens puts it one click away,
              and runs it as you, with your permissions and audit log.
            </p>
          </div>
          <dl className="lp-acts">
            {actions.map(([title, body]) => (
              <div key={title}>
                <dt>{title}</dt>
                <dd>{body}</dd>
              </div>
            ))}
          </dl>
        </div>
        <GateWindow />
      </div>
    </section>
  );
}

function GateWindow() {
  const steps: { label: string; state: 'pass' | 'wait' }[] = [
    { label: 'Tests', state: 'pass' },
    { label: 'Staging', state: 'pass' },
    { label: 'Bake 3:00', state: 'pass' },
    { label: 'Production', state: 'wait' },
  ];
  return (
    <div
      className="lp-gate"
      role="img"
      aria-label="Deploy 10 waiting for approval after a three-minute bake in staging"
    >
      <div className="lp-window-bar">
        <span>
          Deploy #10 <i>·</i> in progress
        </span>
      </div>
      <ol className="lp-steps">
        {steps.map((step) => (
          <li key={step.label} className={`is-${step.state}`}>
            <StateDot state={step.state} />
            {step.label}
          </li>
        ))}
      </ol>
      <div className="lp-gate-card">
        <strong>3 environments waiting for approval</strong>
        <span>Baked in staging for 3:06 with every health check passing. Reviewer: @ShravanJanwade</span>
        <div>
          <span className="lp-fake">Reject</span>
          <span className="lp-fake lp-fake-primary">Approve and deploy</span>
        </div>
      </div>
    </div>
  );
}

/* ---------- the close: set in type ---------- */

function Close({ signedIn }: { signedIn: boolean }) {
  return (
    <section className="lp-close" aria-labelledby="lp-close-title">
      <div className="lp-wrap">
        <h2 id="lp-close-title">See it on a real failure.</h2>
        <div className="lp-close-row">
          <p>
            Open the run where France Central broke and the other two regions didn&rsquo;t, and read why in
            one screen.
          </p>
          <div className="lp-cta">
            <Link className="lp-btn lp-btn-primary lp-btn-lg" to={LIVE_RUN}>
              See the failed run <ArrowRight size={16} aria-hidden />
            </Link>
            <Link
              className="lp-btn lp-btn-quiet lp-btn-lg"
              to={signedIn ? '/repositories' : '/login?mode=signup'}
            >
              {signedIn ? 'Connect a repository' : 'Try it on your repository'}
            </Link>
          </div>
        </div>
      </div>
    </section>
  );
}

/* ---------- the footer: one statement, then the links ---------- */

function StatementFooter() {
  return (
    <footer className="lp-footer">
      <div className="lp-wrap">
        <p className="lp-footer-statement">Root-cause analysis for CI/CD, with the fix one click away.</p>
        <div className="lp-footer-grid">
          <Brand />
          <nav aria-label="Product">
            <p>Product</p>
            <Link to={LIVE}>Live repository</Link>
            <a href="#film">Film</a>
            <Link to={DEMO}>Recorded demo</Link>
            <Link to="/benchmark">Accuracy</Link>
          </nav>
          <nav aria-label="Developers">
            <p>Developers</p>
            <Link to="/documentation">Documentation</Link>
            <a href={SOURCE} target="_blank" rel="noreferrer">
              GitHub <ArrowUpRight size={12} aria-hidden />
            </a>
          </nav>
          <nav aria-label="Account">
            <p>Account</p>
            <Link to="/login">Sign in</Link>
            <Link to="/login?mode=signup">Create an account</Link>
          </nav>
        </div>
      </div>
    </footer>
  );
}
