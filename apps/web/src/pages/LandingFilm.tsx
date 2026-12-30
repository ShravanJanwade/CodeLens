import { useEffect, useImperativeHandle, useRef, useState, type Ref } from 'react';
import { Link } from 'react-router-dom';
import { ArrowRight, Captions, CaptionsOff, Play, RotateCcw } from 'lucide-react';
import { DEMO_REPO } from '../features/delivery/types';
import film from '../assets/film/codelens-film.mp4';
import captions from '../assets/film/captions.en.vtt?no-inline';
import poster from '../assets/film/poster-1600.webp';
import posterSmall from '../assets/film/poster-960.webp';

const DEMO = `/r/${DEMO_REPO}`;

/** How long the film runs, for the button that starts it. */
export const FILM_LENGTH = '2:20';

/** The film's own marks, in seconds. A round names the run it is about. */
const CHAPTERS: { at: number; end: number; title: string; note: string; run?: number }[] = [
  { at: 10.55, end: 36.14, title: 'The promo test', note: 'Round 1, run #2183', run: 2183 },
  { at: 36.14, end: 56.84, title: 'The discount code', note: 'Round 2, run #2179', run: 2179 },
  { at: 56.84, end: 85.7, title: 'One release, three regions', note: 'Round 3, run #2184', run: 2184 },
  { at: 85.7, end: 95.86, title: 'Maintainer actions', note: 'Review, pull request, re-run' },
  { at: 95.86, end: 115.34, title: 'How it decides', note: 'Weighted rules in TypeScript' },
  { at: 115.34, end: 131.52, title: 'The benchmark', note: '240 synthetic failures' },
];

export interface FilmHandle {
  /** Brings the film on screen and plays it. */
  watch: () => void;
}

/**
 * poster   nothing is downloaded until someone presses play
 * loading  the poster stays up until the first frame is ready
 * on       the browser's own controls: seek, volume, speed, full screen
 * ended    the film's last line is "pick a failed run", so those runs follow
 * failed   the poster again, with a way to retry
 */
type Phase = 'poster' | 'loading' | 'on' | 'ended' | 'failed';

export function LandingFilm({ ref }: { ref?: Ref<FilmHandle> }) {
  const section = useRef<HTMLElement>(null);
  const stage = useRef<HTMLDivElement>(null);
  const video = useRef<HTMLVideoElement>(null);
  const after = useRef<HTMLDivElement>(null);
  const takeFocus = useRef(false);
  const [phase, setPhase] = useState<Phase>('poster');
  const [time, setTime] = useState(0);
  const [captioned, setCaptioned] = useState(false);

  /** Plays from a mark, or carries on from where the film is when `from` is null. */
  const play = (from: number | null, focus: boolean) => {
    const node = video.current;
    if (!node) return;
    takeFocus.current = focus;
    if (phase === 'failed') node.load();
    if (from !== null) {
      const seek = () => {
        node.currentTime = from;
      };
      // Before the film's header arrives there is nothing to seek in yet.
      if (node.readyState > 0) seek();
      else node.addEventListener('loadedmetadata', seek, { once: true });
      setTime(from);
    }
    if (phase !== 'on') setPhase('loading');
    node.play().catch((error: DOMException) => {
      // A browser that refuses sound without another press gets its own play button.
      if (error.name === 'NotAllowedError') setPhase('on');
      else if (error.name !== 'AbortError') setPhase('failed');
    });
  };

  const bringIntoView = (target: HTMLElement | null, block: ScrollLogicalPosition) => {
    const still = window.matchMedia?.('(prefers-reduced-motion: reduce)')?.matches === true;
    target?.scrollIntoView({ behavior: still ? 'auto' : 'smooth', block });
  };

  useImperativeHandle(ref, () => ({
    watch: () => {
      const top = section.current?.getBoundingClientRect().top ?? 0;
      const bottom = stage.current?.getBoundingClientRect().bottom ?? 0;
      // The heading comes along when the screen has room for it and the whole film.
      if (bottom - top <= window.innerHeight) bringIntoView(section.current, 'start');
      else bringIntoView(stage.current, 'center');
      play(phase === 'on' ? null : 0, true);
    },
  }));

  // The browser's own menu can switch captions too, so the button follows the track.
  useEffect(() => {
    const tracks = video.current?.textTracks;
    if (!tracks) return;
    const follow = () => setCaptioned(tracks[0]?.mode === 'showing');
    tracks.addEventListener('change', follow);
    return () => tracks.removeEventListener('change', follow);
  }, []);

  useEffect(() => {
    if (phase === 'ended' && stage.current?.contains(document.activeElement))
      after.current?.focus({ preventScroll: true });
  }, [phase]);

  const toggleCaptions = () => {
    const track = video.current?.textTracks[0];
    if (track) track.mode = captioned ? 'disabled' : 'showing';
  };

  const waiting = phase === 'poster' || phase === 'loading' || phase === 'failed';

  return (
    <section className="lp-section lp-film" id="film" ref={section} aria-labelledby="lp-film-title">
      <div className="lp-wrap">
        <div className="lp-frame-head">
          <h2 id="lp-film-title">Guess the cause before CodeLens does.</h2>
          <p>
            Three failed builds, one short film. Make your call, then see the evidence behind the answer. All
            three runs are in the{' '}
            <Link className="lp-link" to={`${DEMO}/delivery`}>
              recorded demo
            </Link>
            , logs and history included.
          </p>
        </div>

        <div className="lp-film-grid">
          <div className="lp-stage" ref={stage}>
            <video
              ref={video}
              src={film}
              preload="none"
              playsInline
              controls={phase === 'on'}
              tabIndex={phase === 'on' ? 0 : -1}
              aria-label="CodeLens film: What broke the build?"
              onPlaying={() => {
                setPhase('on');
                if (takeFocus.current) video.current?.focus({ preventScroll: true });
                takeFocus.current = false;
              }}
              onTimeUpdate={(event) => {
                // A failed load reports 0:00, which would lose the chapter to retry from.
                if (event.currentTarget.readyState > 0) setTime(event.currentTarget.currentTime);
              }}
              onEnded={(event) => {
                leaveFullScreen(event.currentTarget);
                setPhase('ended');
              }}
              onError={() => setPhase('failed')}
            >
              <track kind="captions" src={captions} srcLang="en" label="English" />
            </video>

            <button
              type="button"
              className={`lp-poster${waiting ? '' : ' is-off'}`}
              aria-label={
                phase === 'failed'
                  ? 'The film did not load. Try again'
                  : `Watch the film: What broke the build? ${FILM_LENGTH}, with captions`
              }
              aria-busy={phase === 'loading'}
              onClick={() => play(phase === 'failed' ? time : 0, true)}
            >
              <img
                src={poster}
                srcSet={`${posterSmall} 960w, ${poster} 1600w`}
                sizes="(min-width: 1440px) 954px, (min-width: 1180px) 66vw, 90vw"
                width={1600}
                height={900}
                alt=""
                loading="lazy"
                decoding="async"
              />
              <span className={`lp-play${phase === 'loading' ? ' is-loading' : ''}`}>
                {phase === 'failed' ? <RotateCcw aria-hidden /> : <Play aria-hidden />}
              </span>
            </button>
            {/* Always in the page, so a screen reader hears the message arrive. */}
            <p className="lp-poster-note" role="status">
              {phase === 'failed' && 'The film didn’t load. Try again.'}
            </p>

            {phase === 'ended' && (
              <div
                className="lp-after"
                ref={after}
                tabIndex={-1}
                role="group"
                aria-labelledby="lp-after-title"
              >
                <p id="lp-after-title">Your turn. Pick a failed run.</p>
                <ul>
                  {CHAPTERS.filter((chapter) => chapter.run).map((chapter) => (
                    <li key={chapter.run}>
                      <Link to={`${DEMO}/runs/${chapter.run}`}>
                        <i className="lp-state lp-state-fail" />
                        <span>Run #{chapter.run}</span>
                        <strong>{chapter.title}</strong>
                        <ArrowRight size={16} aria-hidden />
                      </Link>
                    </li>
                  ))}
                </ul>
                <div className="lp-after-actions">
                  <Link className="lp-btn lp-btn-primary lp-btn-sm lp-after-demo" to={`${DEMO}/delivery`}>
                    See the failed runs
                  </Link>
                  <button
                    type="button"
                    className="lp-btn lp-btn-quiet lp-btn-sm"
                    onClick={() => play(0, true)}
                  >
                    <RotateCcw size={14} aria-hidden /> Watch again
                  </button>
                </div>
              </div>
            )}
          </div>

          <div className="lp-chapters">
            <div className="lp-chapters-head">
              <h3 id="lp-chapters-title">Chapters</h3>
              <button type="button" className="lp-cc" aria-pressed={captioned} onClick={toggleCaptions}>
                {captioned ? <Captions size={16} aria-hidden /> : <CaptionsOff size={16} aria-hidden />}
                Captions
              </button>
            </div>
            <ol aria-labelledby="lp-chapters-title">
              {CHAPTERS.map((chapter) => {
                const done = Math.min(1, Math.max(0, (time - chapter.at) / (chapter.end - chapter.at)));
                const now = phase !== 'poster' && time >= chapter.at && time < chapter.end;
                return (
                  <li key={chapter.at}>
                    <button
                      type="button"
                      className={`lp-chapter${now ? ' is-now' : ''}`}
                      aria-current={now ? 'true' : undefined}
                      onClick={() => {
                        bringIntoView(stage.current, 'nearest');
                        play(chapter.at, false);
                      }}
                    >
                      <i className="lp-chapter-line">
                        <b style={{ transform: `scaleX(${done})` }} />
                      </i>
                      <span className="lp-chapter-at">
                        <span>{clock(chapter.at)}</span>
                        <Play size={13} aria-hidden />
                      </span>
                      <span className="lp-chapter-text">
                        <strong>{chapter.title}</strong>
                        <span>{chapter.note}</span>
                      </span>
                    </button>
                  </li>
                );
              })}
            </ol>
          </div>
        </div>
      </div>
    </section>
  );
}

function clock(seconds: number) {
  return `${Math.floor(seconds / 60)}:${String(Math.floor(seconds % 60)).padStart(2, '0')}`;
}

/** The film ends on black, so full screen hands back to the page and its next step. */
function leaveFullScreen(
  node: HTMLVideoElement & { webkitDisplayingFullscreen?: boolean; webkitExitFullscreen?: () => void },
) {
  if (document.fullscreenElement === node) void document.exitFullscreen();
  else if (node.webkitDisplayingFullscreen) node.webkitExitFullscreen?.();
}
