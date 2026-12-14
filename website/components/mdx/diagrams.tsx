import type { ReactNode } from 'react';

/**
 * Div-based architecture diagrams for documentation pages.
 *
 * They render on the server, follow the light/dark theme, stay readable on
 * small screens, and are searchable text (unlike Mermaid SVGs). Colours are
 * defined once in app/global.css under the `cd-` prefix.
 */

export type Tone = 'gdscript' | 'csharp' | 'cpp' | 'godot' | 'game' | 'data' | 'neutral';

const toneLabels: Record<Tone, string> = {
  gdscript: 'GDScript',
  csharp: 'C#',
  cpp: 'C++20',
  godot: 'Godot',
  game: 'Your game',
  data: 'Data',
  neutral: '',
};

function cx(...names: Array<string | false | undefined>): string {
  return names.filter(Boolean).join(' ');
}

/** Inline language-tier badge: `<Tier tone="cpp" />`. */
export function Tier({ tone, children }: { tone: Tone; children?: ReactNode }) {
  return <span className={cx('cd-badge', `cd-tone-${tone}`)}>{children ?? toneLabels[tone]}</span>;
}

export type StatusState = 'done' | 'ready' | 'planned' | 'prototype';

const statusLabels: Record<StatusState, string> = {
  done: 'Implemented',
  ready: 'Next up',
  planned: 'Planned',
  prototype: 'Prototype',
};

/** Inline delivery-status badge: `<Status state="planned" milestone="M2" />`. */
export function Status({
  state,
  milestone,
  children,
}: {
  state: StatusState;
  milestone?: string;
  children?: ReactNode;
}) {
  return (
    <span className={cx('cd-status', `cd-status-${state}`)}>
      <span aria-hidden="true" className="cd-status-dot" />
      {children ?? statusLabels[state]}
      {milestone ? <span className="cd-status-milestone">{milestone}</span> : null}
    </span>
  );
}

/** Colour legend for the tier tones used in a diagram. */
export function Legend({ tones }: { tones: Tone[] }) {
  return (
    <div aria-label="Legend" className="cd-legend">
      {tones.map((tone) => (
        <span className="cd-legend-item" key={tone}>
          <span aria-hidden="true" className={cx('cd-swatch', `cd-tone-${tone}`)} />
          {toneLabels[tone]}
        </span>
      ))}
      <span className="cd-legend-item">
        <span aria-hidden="true" className="cd-swatch cd-swatch-planned" />
        Planned
      </span>
    </div>
  );
}

export type LayerSpec = {
  title: string;
  tone: Tone;
  subtitle?: string;
  items: string[];
  planned?: boolean;
};

/**
 * A top-to-bottom layer stack. Each layer may only call the layers below it.
 */
export function LayerStack({ layers, caption }: { layers: LayerSpec[]; caption?: string }) {
  return (
    <figure className="cd-figure">
      <div className="cd-stack">
        {layers.map((layer, index) => (
          <div key={layer.title}>
            {index > 0 ? (
              <div aria-hidden="true" className="cd-stack-arrow">
                ↓
              </div>
            ) : null}
            <section
              aria-label={layer.title}
              className={cx('cd-layer', `cd-tone-${layer.tone}`, layer.planned && 'cd-planned')}
            >
              <header className="cd-layer-header">
                <strong>{layer.title}</strong>
                {layer.subtitle ? <span className="cd-layer-subtitle">{layer.subtitle}</span> : null}
              </header>
              <ul className="cd-chips">
                {layer.items.map((item) => (
                  <li className="cd-chip" key={item}>
                    {item}
                  </li>
                ))}
              </ul>
            </section>
          </div>
        ))}
      </div>
      {caption ? <figcaption className="cd-caption">{caption}</figcaption> : null}
    </figure>
  );
}

export type FlowStep =
  | string
  | {
      label: string;
      note?: string;
      tone?: Tone;
      planned?: boolean;
    };

/**
 * A left-to-right pipeline of steps joined by arrows. Wraps on narrow screens.
 * Use `numbered` for ordered stages such as the simulation tick.
 */
export function Flow({
  steps,
  caption,
  numbered = false,
}: {
  steps: FlowStep[];
  caption?: string;
  numbered?: boolean;
}) {
  return (
    <figure className="cd-figure">
      <ol className={cx('cd-flow', numbered && 'cd-flow-numbered')}>
        {steps.map((step, index) => {
          const spec = typeof step === 'string' ? { label: step } : step;
          return (
            <li
              className={cx(
                'cd-flow-step',
                `cd-tone-${spec.tone ?? 'neutral'}`,
                spec.planned && 'cd-planned',
              )}
              key={`${index}-${spec.label}`}
            >
              {numbered ? <span className="cd-flow-index">{index + 1}</span> : null}
              <span className="cd-flow-label">{spec.label}</span>
              {spec.note ? <span className="cd-flow-note">{spec.note}</span> : null}
            </li>
          );
        })}
      </ol>
      {caption ? <figcaption className="cd-caption">{caption}</figcaption> : null}
    </figure>
  );
}

/**
 * A C4-style boundary that groups boxes: a system, a container, or a folder
 * that ships together. Boundaries nest.
 */
export function Boundary({
  title,
  subtitle,
  columns = 2,
  dashed = false,
  children,
}: {
  title: string;
  subtitle?: string;
  columns?: 1 | 2 | 3 | 4;
  dashed?: boolean;
  children: ReactNode;
}) {
  return (
    <section aria-label={title} className={cx('cd-boundary', dashed && 'cd-boundary-dashed')}>
      <header className="cd-boundary-header">
        <strong>{title}</strong>
        {subtitle ? <span>{subtitle}</span> : null}
      </header>
      <div className={cx('cd-grid', `cd-grid-${columns}`)}>{children}</div>
    </section>
  );
}

/** One element inside a `Boundary`: a container, component, or module. */
export function Box({
  title,
  tone = 'neutral',
  tech,
  planned,
  milestone,
  children,
}: {
  title: string;
  tone?: Tone;
  tech?: string;
  planned?: boolean;
  milestone?: string;
  children?: ReactNode;
}) {
  return (
    <div className={cx('cd-box', `cd-tone-${tone}`, planned && 'cd-planned')}>
      <div className="cd-box-title">
        <strong>{title}</strong>
        {milestone ? <span className="cd-status-milestone">{milestone}</span> : null}
      </div>
      {tech ? <div className="cd-box-tech">[{tech}]</div> : null}
      {children ? <div className="cd-box-body">{children}</div> : null}
    </div>
  );
}

/** A figure wrapper for one or more `Boundary` blocks, with an optional caption. */
export function Diagram({ caption, children }: { caption?: string; children: ReactNode }) {
  return (
    <figure className="cd-figure">
      <div className="cd-diagram">{children}</div>
      {caption ? <figcaption className="cd-caption">{caption}</figcaption> : null}
    </figure>
  );
}
