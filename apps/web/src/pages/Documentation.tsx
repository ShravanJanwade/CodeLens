import { useEffect, useState, type MouseEvent } from 'react';
import { Link } from 'react-router-dom';
import { ArrowRight, ArrowUpRight } from 'lucide-react';

/**
 * The product documentation: what CodeLens reads, how it reaches a
 * verdict, how far to trust that verdict, and how to run it. The
 * figures and file names here come from the README and the code; keep
 * them in step when either changes.
 */

const SOURCE = 'https://github.com/ShravanJanwade/CodeLens';
const DOCS = `${SOURCE}/blob/master/docs`;

const SECTIONS = [
  { id: 'start', title: 'Where to look first' },
  { id: 'questions', title: 'The three questions' },
  { id: 'engine', title: 'How a verdict is reached' },
  { id: 'accuracy', title: 'How far to trust the figure' },
  { id: 'actions', title: 'Acting on a diagnosis' },
  { id: 'connect', title: 'Your own repository' },
  { id: 'real', title: 'Seeded, real and not built' },
  { id: 'local', title: 'Run it locally' },
  { id: 'more', title: 'More tools and reading' },
] as const;

const IDS = SECTIONS.map((section) => section.id);

const CONFIG = `{
  "deployConfig": "config/deploy/{environment}.json",
  "environments": {
    "production-eu": {
      "tier": "production",
      "region": "francecentral",
      "regionLabel": "France Central",
      "provider": "azure"
    }
  }
}`;

const LOCAL = `corepack pnpm install
corepack pnpm run setup    # migrate and seed the demo workspace
corepack pnpm dev          # web on :3000, API on :4000`;

const QUESTIONS_HEAD = ['Question', "Why one run can't answer it", 'What CodeLens does'];
const QUESTIONS = [
  [
    'Why is it red?',
    'An assertion failure, an OOM kill and a rejected credential all exit 1.',
    'Names one of 8 root causes, with the evidence behind the verdict.',
  ],
  [
    'Is my change to blame?',
    'A flake and a regression look the same in one run; the difference shows only across branches, over time.',
    'Clears or convicts the commit from per-test flake history and cross-branch spread.',
  ],
  [
    'What does this change touch?',
    'The diff shows what changed, not what depends on it.',
    'Walks the import graph backwards to every downstream file, service and endpoint.',
  ],
];

const SIGNALS_HEAD = ['Source', 'Reads', 'Example signal'];
const SIGNALS = [
  ['log', '15 ordered log signatures', 'oom-kill, auth-expired'],
  ['history', 'Per-test flake rates, cross-branch spread, the previous run', 'branch-was-green'],
  ['topology', 'Sibling deploys per region, config divergence', 'region-isolated-failure'],
  ['diff', 'Changed paths against the failing modules', 'diff-touches-failing-area'],
  ['metrics', 'Runner memory and disk, duration against baseline', 'runner-memory-saturated'],
];

const ACTIONS_HEAD = ['Diagnosis', 'Action'];
const ACTIONS = [
  [
    'Config drift',
    "A pull request that gives the failing environment's settings the keys its healthy siblings set, shown as a diff first.",
  ],
  ['Known flaky test', 'Re-run the failed jobs, or quarantine the test in a pull request that says why.'],
  ['Timeout, credential, capacity', 'Re-run the failed jobs, or a single job.'],
  ['Regression, migration', 'The blamed commit, and a re-run once it is fixed.'],
];

/**
 * A reference table. On a phone each row becomes a short block, and the
 * cells after the first carry their column name, so nothing scrolls sideways.
 */
function DocTable({ head, rows, mono = [] }: { head: string[]; rows: string[][]; mono?: number[] }) {
  return (
    <div className="doc-table table-wrap">
      <table className="data">
        <thead>
          <tr>
            {head.map((label) => (
              <th key={label}>{label}</th>
            ))}
          </tr>
        </thead>
        <tbody>
          {rows.map((row) => (
            <tr key={row[0]}>
              {row.map((cell, index) => (
                <td
                  key={head[index]}
                  data-label={index > 0 ? head[index] : undefined}
                  className={mono.includes(index) ? 'mono' : undefined}
                >
                  {index === 0 && !mono.includes(0) ? <strong>{cell}</strong> : cell}
                </td>
              ))}
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

/**
 * The section being read: the last one whose top has passed a line a
 * third of the way down the screen, or the final one near the end.
 */
function useActiveSection(ids: readonly string[]) {
  const [active, setActive] = useState<string>(ids[0]);

  useEffect(() => {
    let frame = 0;
    const measure = () => {
      frame = 0;
      const line = window.innerHeight / 3;
      let current = ids[0];
      for (const id of ids) {
        const top = document.getElementById(id)?.getBoundingClientRect().top;
        if (top !== undefined && top <= line) current = id;
      }
      const page = document.scrollingElement ?? document.documentElement;
      if (page.scrollTop + page.clientHeight >= page.scrollHeight - 40) current = ids[ids.length - 1];
      setActive(current);
    };
    const schedule = () => {
      if (!frame) frame = requestAnimationFrame(measure);
    };
    measure();
    // Captured on window, so it hears whichever element does the scrolling.
    window.addEventListener('scroll', schedule, { passive: true, capture: true });
    window.addEventListener('resize', schedule);
    return () => {
      cancelAnimationFrame(frame);
      window.removeEventListener('scroll', schedule, { capture: true });
      window.removeEventListener('resize', schedule);
    };
  }, [ids]);

  return active;
}

function scrollToSection(id: string, instant: boolean) {
  const target = document.getElementById(id);
  if (!target) return false;
  const reduce = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  target.scrollIntoView({ behavior: instant || reduce ? 'auto' : 'smooth', block: 'start' });
  target.focus({ preventScroll: true });
  return true;
}

export default function Documentation() {
  const active = useActiveSection(IDS);

  // The page loads after the browser has tried to honour a #fragment.
  useEffect(() => {
    const id = window.location.hash.slice(1);
    if (id) scrollToSection(id, true);
  }, []);

  const jump = (event: MouseEvent<HTMLAnchorElement>, id: string) => {
    // A keyboard press arrives as a click with no pointer detail: move at once.
    if (!scrollToSection(id, event.detail === 0)) return;
    event.preventDefault();
    window.history.replaceState(window.history.state, '', `#${id}`);
  };

  return (
    <div className="dl-page doc">
      <header className="dl-head">
        <div className="dl-head-main">
          <h1>Documentation</h1>
          <p>
            How CodeLens reads a failed GitHub Actions run, how far to trust what it says, and how to run it
            yourself.
          </p>
        </div>
      </header>

      <div className="doc-layout">
        <article className="doc-body">
          <section id="start" className="doc-section" tabIndex={-1}>
            <h2>Where to look first</h2>
            <dl className="doc-rows">
              <div>
                <dt>Live repository</dt>
                <dd>
                  <p>
                    northwind-commerce, a real TypeScript monorepo whose GitHub Actions release to three Azure
                    regions. CodeLens reads its runs, logs and deployments when you open the page. Anyone can
                    look; its maintainers sign in with GitHub to act.
                  </p>
                  <Link className="link" to="/live">
                    See the live repository <ArrowRight size={13} />
                  </Link>
                </dd>
              </div>
              <div>
                <dt>Recorded demo</dt>
                <dd>
                  <p>
                    A seeded five-service monorepo with 41 pipeline runs across three production regions. The
                    runs are seeded, but every diagnosis comes from the real classifier, and each screen says
                    so.
                  </p>
                  <Link className="link" to="/demo">
                    See the recorded demo <ArrowRight size={13} />
                  </Link>
                </dd>
              </div>
              <div>
                <dt>Diagnosis accuracy</dt>
                <dd>
                  <p>
                    The classifier scored on 240 labelled failures, with its confusion matrix, the ablation
                    and every case it got wrong.
                  </p>
                  <Link className="link" to="/benchmark">
                    Read the benchmark <ArrowRight size={13} />
                  </Link>
                </dd>
              </div>
            </dl>
            <p className="doc-note">
              The hosted copy scales to zero when nobody is using it, so the first load after an idle spell
              takes about a minute.
            </p>
          </section>

          <section id="questions" className="doc-section" tabIndex={-1}>
            <h2>The three questions</h2>
            <p>
              CI gives you an exit code and the log. Deciding whether you are blocked takes three answers that
              no single run contains.
            </p>
            <DocTable head={QUESTIONS_HEAD} rows={QUESTIONS} />
          </section>

          <section id="engine" className="doc-section" tabIndex={-1}>
            <h2>How a verdict is reached</h2>
            <p>
              The engine is a pure function in{' '}
              <code className="code-inline">packages/shared/src/diagnosis.ts</code>, with no network and no
              model call. It takes one stage's log, the run's branch and diff, and the history from before the
              run, and returns a verdict with its evidence.
            </p>
            <ol className="doc-steps">
              <li>
                <strong>Signals.</strong> Five readers extract evidence, each tagged with where it came from.
                <DocTable head={SIGNALS_HEAD} rows={SIGNALS} mono={[0, 2]} />
              </li>
              <li>
                <strong>Combination.</strong> Weights combine with noisy-OR,{' '}
                <code className="code-inline">1 − ∏(1 − wᵢ)</code>, so two 0.6 signals combine to 0.84 and the
                total stays below 1.
              </li>
              <li>
                <strong>Suppression.</strong> Some evidence rules a cause out. A process killed for memory
                reports every unfinished test as failed, so an OOM kill discounts the test failures; a test
                that is known to be flaky on other branches clears this diff.
              </li>
              <li>
                <strong>Confidence.</strong> Discounted by how close the runner-up is. Below a floor the
                engine answers <code className="code-inline">unknown</code>.
              </li>
            </ol>
            <p>
              Each verdict ships with the signals that supported it and the ones that argued against it, so
              you can check the reasoning yourself.
            </p>
          </section>

          <section id="accuracy" className="doc-section" tabIndex={-1}>
            <h2>How far to trust the figure</h2>
            <p>
              The benchmark corpus is synthetic and was written alongside the rules, so read 95.8% as an upper
              bound. These parts hold up regardless:
            </p>
            <ul className="doc-list">
              <li>
                <strong>The ablation.</strong> Re-scored with evidence withheld, log patterns alone reach
                75.0%; flake history adds 9.6 points and region topology 8.3.
              </li>
              <li>
                <strong>The adversarial split.</strong> 90 of the 240 cases carry a decoy signal for the wrong
                cause. Accuracy on them is 88.9%.
              </li>
              <li>
                <strong>The misses are published.</strong> Every misclassification is listed on the{' '}
                <Link className="doc-inline" to="/benchmark">
                  benchmark page
                </Link>
                .
              </li>
              <li>
                <strong>A regression gate.</strong> The benchmark exits non-zero below 85%, so the figure
                can't slip unnoticed.
              </li>
            </ul>
          </section>

          <section id="actions" className="doc-section" tabIndex={-1}>
            <h2>Acting on a diagnosis</h2>
            <p>A diagnosis ends in a next step. Where GitHub can take it, the step is a button on the run.</p>
            <DocTable head={ACTIONS_HEAD} rows={ACTIONS} />
            <p>
              <strong>Roll back</strong> an environment by choosing a release that ran there before: CodeLens
              starts the repository's deploy workflow for that environment alone, at that commit. A release{' '}
              <strong>waiting at a production approval</strong> shows who may approve it, and can be approved
              or rejected in place once its bake in staging is done.
            </p>
            <p>
              <strong>Who can act.</strong> Looking is open to anyone. Acting needs a GitHub sign-in, and
              every action is made as that person, with their own token: GitHub decides whether they can
              write, environment reviewers decide who may approve, and GitHub's audit log records it. CodeLens
              holds no cloud credentials; deploys still run through the repository's own workflow.
            </p>
            <p>
              <strong>What the deploy workflow needs.</strong> A redeploy calls{' '}
              <code className="code-inline">workflow_dispatch</code> with a{' '}
              <code className="code-inline">target</code> environment and a{' '}
              <code className="code-inline">ref</code> commit. CodeLens checks that the workflow accepts both
              before it calls it.
            </p>
          </section>

          <section id="connect" className="doc-section" tabIndex={-1}>
            <h2>Your own repository</h2>
            <p>
              Sign in, connect GitHub under Account &amp; GitHub, and add the repository under Repositories.
              CodeLens indexes a branch (its files, symbols and import graph), so you can read the code and
              investigate a change against its GitHub checks. See CI root causes, at the top of the
              repository's page, shows its GitHub Actions, read the same way as the live example's:
            </p>
            <ul className="doc-list">
              <li>
                Workflows become pipelines, and jobs become stages laid out by their{' '}
                <code className="code-inline">needs</code> graph.
              </li>
              <li>
                Jobs with an <code className="code-inline">environment:</code> become deploy targets.
              </li>
              <li>
                Failing tests found in the logs become flake history, and each failed run is classified using
                only the history from before it.
              </li>
              <li>Runs are read when someone opens the page, so a host that scales to zero stays asleep.</li>
            </ul>
            <p>
              An optional <code className="code-inline">.codelens.json</code> at the repository root labels
              the deploy targets, and names the per-environment settings file to compare when one region fails
              and its siblings pass. Keys under <code className="code-inline">environments</code> are GitHub
              environment names; if the file is missing, each tier comes from the environment's name.
            </p>
            <pre className="code-block doc-code">{CONFIG}</pre>
          </section>

          <section id="real" className="doc-section" tabIndex={-1}>
            <h2>Seeded, real and not built</h2>
            <div className="doc-split">
              <div>
                <h3>Seeded, and labelled in the app</h3>
                <ul className="doc-list">
                  <li>
                    The <code className="code-inline">northwind/commerce-platform</code> demo repository, its
                    41 runs and its three regions.
                  </li>
                  <li>The benchmark corpus.</li>
                </ul>
              </div>
              <div>
                <h3>Not built yet</h3>
                <ul className="doc-list">
                  <li>
                    Ingestion driven by webhooks. Signed webhooks are received and verified, but runs are read
                    when someone looks.
                  </li>
                  <li>Release rehearsal runs only the prepared TaskForge app.</li>
                </ul>
              </div>
            </div>
            <p>
              Everything else is real: GitHub Actions ingestion, the engine and its benchmark, the
              blast-radius traversal, GitHub sign-in with encrypted tokens, and the actions.
            </p>
          </section>

          <section id="local" className="doc-section" tabIndex={-1}>
            <h2>Run it locally</h2>
            <p>Requires Node.js 22 or later and Git; pnpm comes through Corepack.</p>
            <pre className="code-block doc-code">{LOCAL}</pre>
            <p>
              Then go to <code className="code-inline">localhost:3000/demo</code> for the seeded workspace,
              with no account needed. <code className="code-inline">corepack pnpm test</code> runs the engine,
              API and integration tests, and <code className="code-inline">corepack pnpm bench</code>{' '}
              re-scores the benchmark and prints the ablation.
            </p>
          </section>

          <section id="more" className="doc-section" tabIndex={-1}>
            <h2>More tools and reading</h2>
            <p>
              <strong>Release rehearsal</strong> runs the prepared TaskForge app over real HTTP with SQL
              instrumentation, and measures p95 latency and query counts. It caught an N+1 regression, 2
              queries becoming 22, which the test suite now asserts.{' '}
              <Link className="doc-inline" to="/recorded">
                See a recorded rehearsal
              </Link>
              .
            </p>
            <p>
              Incident examples, services, agent activity and evaluations come from an earlier,
              incident-focused version of CodeLens. They stay under More tools in the workspace for reference.
            </p>
            <ul className="doc-links">
              <li>
                <a href={`${SOURCE}#readme`} target="_blank" rel="noreferrer">
                  The README <ArrowUpRight size={13} />
                </a>
              </li>
              <li>
                <a href={`${DOCS}/release-platform.md`} target="_blank" rel="noreferrer">
                  Architecture, execution model and limitations <ArrowUpRight size={13} />
                </a>
              </li>
              <li>
                <a href={`${DOCS}/deploy-full-workspace.md`} target="_blank" rel="noreferrer">
                  Deployment, OAuth and environment setup <ArrowUpRight size={13} />
                </a>
              </li>
              <li>
                <a href={`${DOCS}/deploy-azure.md`} target="_blank" rel="noreferrer">
                  Hosting on Azure Container Apps, scaling to zero <ArrowUpRight size={13} />
                </a>
              </li>
              <li>
                <a href={`${DOCS}/verification.md`} target="_blank" rel="noreferrer">
                  Tests and verification results <ArrowUpRight size={13} />
                </a>
              </li>
            </ul>
          </section>
        </article>

        <nav className="doc-toc" aria-label="On this page">
          <p className="doc-toc-label">On this page</p>
          <ol>
            {SECTIONS.map((section) => (
              <li key={section.id}>
                <a
                  href={`#${section.id}`}
                  aria-current={active === section.id ? 'location' : undefined}
                  onClick={(event) => jump(event, section.id)}
                >
                  {section.title}
                </a>
              </li>
            ))}
          </ol>
        </nav>
      </div>
    </div>
  );
}
