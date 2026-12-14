import Image from 'next/image';
import Link from 'next/link';
import { source } from '@/lib/source';

const features = [
  {
    number: '01',
    title: 'Modular by design',
    description: 'Enable only the modules your game needs: navigation, movement, combat, vision, economy.',
  },
  {
    number: '02',
    title: 'Built for Godot',
    description: 'Godot 4.8 .NET nodes, resources, and signals, in 2D and 3D.',
  },
  {
    number: '03',
    title: 'Loosely connected',
    description: 'Modules talk through entity IDs and editor-wired event channels.',
  },
  {
    number: '04',
    title: 'Made to extend',
    description: 'GDScript for glue, C# for rules, C++ for the heavy kernels.',
  },
];

const documentationSections = [
  {
    title: 'Get started',
    description: 'Requirements, project status, and how to run the demo.',
    href: '/docs/getting-started',
    number: '01',
  },
  {
    title: 'Architecture',
    description: 'Modules, entity IDs, events, 2D/3D, and language tiers.',
    href: '/docs/architecture',
    number: '02',
  },
  {
    title: 'Demos',
    description: 'Technical scenes that show each feature in 2D and 3D.',
    href: '/docs/demos',
    number: '03',
  },
  {
    title: 'Roadmap',
    description: 'Milestones to the first release and where we are now.',
    href: '/docs/roadmap',
    number: '04',
  },
];

const portugueseDocumentationSections = [
  {
    title: 'Primeiros passos',
    description: 'Requisitos, estado do projeto e como executar a demonstração.',
    href: '/docs/getting-started',
    number: '01',
  },
  {
    title: 'Arquitetura',
    description: 'Módulos, IDs de entidade, eventos, 2D/3D e camadas de linguagem.',
    href: '/docs/architecture',
    number: '02',
  },
  {
    title: 'Demonstrações',
    description: 'Cenas técnicas que mostram cada recurso em 2D e 3D.',
    href: '/docs/demos',
    number: '03',
  },
  {
    title: 'Roteiro',
    description: 'Marcos até a primeira versão e o estado atual.',
    href: '/docs/roadmap',
    number: '04',
  },
];

const githubUrl = 'https://github.com/rluders/cohors';
const assetPrefix = process.env.GITHUB_PAGES === 'true' ? '/cohors' : '';

export function HomePage({ locale = 'en' }: { locale?: 'en' | 'pt-br' }) {
  const localizedFeatures =
    locale === 'pt-br'
      ? [
          { number: '01', title: 'Modular por design', description: 'Ative apenas os módulos que o jogo precisa: navegação, movimento, combate, visão, economia.' },
          { number: '02', title: 'Feito para Godot', description: 'Nós, recursos e sinais do Godot 4.8 .NET, em 2D e 3D.' },
          { number: '03', title: 'Baixo acoplamento', description: 'Módulos se comunicam por IDs de entidade e canais de eventos do editor.' },
          { number: '04', title: 'Pronto para expandir', description: 'GDScript para ligação, C# para regras, C++ para os núcleos pesados.' },
        ]
      : features;
  const pages = source.getPages(locale);
  const firstPage = pages.find((page) => page.data.title === 'Getting started') ?? pages.at(0);
  const localizedHomePath = `/${locale}`;
  const docsPath = `/${locale}/docs`;
  const localizedDocumentationSections =
    locale === 'pt-br' ? portugueseDocumentationSections : documentationSections;

  return (
    <main className="home-shell">
      <header className="home-nav">
        <Link className="home-brand" href={localizedHomePath} aria-label="Cohors home">
          <Image
            src={`${assetPrefix}/logo-icon.png`}
            alt=""
            width={42}
            height={42}
            className="home-brand-icon"
            priority
          />
          <span>
            <strong>Cohors</strong>
            <small>REAL-TIME STRATEGY FRAMEWORK</small>
          </span>
        </Link>
        <nav className="home-nav-links" aria-label="Main navigation">
          <Link href={docsPath}>{locale === 'pt-br' ? 'Documentação' : 'Documentation'}</Link>
          <Link href={`/${locale}/changelog`}>{locale === 'pt-br' ? 'Novidades' : 'Changelog'}</Link>
          <Link href={locale === 'pt-br' ? '/en' : '/pt-br'}>
            {locale === 'pt-br' ? 'English' : 'Português (Brasil)'}
          </Link>
          <a href={githubUrl} target="_blank" rel="noreferrer">
            GitHub <span aria-hidden="true">↗</span>
          </a>
        </nav>
      </header>

      <section className="home-hero" aria-labelledby="hero-heading">
        <div className="home-hero-art">
          <Image
            src={`${assetPrefix}/hero.png`}
            alt="COHORS Real-Time Strategy Framework — modular, ECS-based, event-driven, and extensible."
            width={2000}
            height={667}
            priority
            sizes="(max-width: 860px) 100vw, 1240px"
          />
        </div>
        <div className="home-hero-copy">
          <span className="home-eyebrow">
            <span className="home-status-dot" aria-hidden="true" />
            {locale === 'pt-br' ? 'Framework open source · Godot 4' : 'Open-source framework · Godot 4'}
          </span>
          <h1 id="hero-heading">
            {locale === 'pt-br'
              ? 'Crie os sistemas por trás do seu próximo grande jogo de estratégia.'
              : 'Build the systems behind your next great strategy game.'}
          </h1>
          <p>
            {locale === 'pt-br'
              ? 'Uma base prática para jogos de estratégia em tempo real: entidades reutilizáveis, gerenciadores especializados e sistemas de jogo orientados a sinais, prontos para você adaptar.'
              : 'A practical foundation for real-time strategy games: reusable entities, focused managers, and signal-driven gameplay systems—all ready to make your own.'}
          </p>
          <div className="home-actions">
            {firstPage && (
              <Link className="home-button home-button-primary" href={firstPage.url}>
                {locale === 'pt-br' ? 'Explorar a documentação' : 'Explore the docs'}{' '}
                <span aria-hidden="true">→</span>
              </Link>
            )}
            <a className="home-button home-button-secondary" href={githubUrl} target="_blank" rel="noreferrer">
              {locale === 'pt-br' ? 'Ver no GitHub' : 'View on GitHub'}{' '}
              <span aria-hidden="true">↗</span>
            </a>
          </div>
          <p className="home-note">
            <span aria-hidden="true">✦</span>{' '}
            {locale === 'pt-br'
              ? 'Um projeto em evolução para aprendizado, experimentação e desenvolvimento de jogos.'
              : 'An evolving project for learning, experimentation, and game development.'}
          </p>
        </div>
      </section>

      <section className="home-section home-features" aria-labelledby="features-heading">
        <div className="home-section-heading">
          <span className="home-section-kicker">
            {locale === 'pt-br' ? 'Uma base sólida' : 'A solid foundation'}
          </span>
          <h2 id="features-heading">
            {locale === 'pt-br' ? 'Sistemas flexíveis. As regras do seu jogo.' : 'Flexible systems. Your game’s rules.'}
          </h2>
          <p>
            {locale === 'pt-br'
              ? 'Mantenha os sistemas de jogo focados e conecte-os sem acoplamentos rígidos.'
              : 'Keep gameplay pieces focused and connect them without hard-wiring everything together.'}
          </p>
        </div>
        <div className="home-feature-grid">
          {localizedFeatures.map((feature) => (
            <article className="home-feature-card" key={feature.number}>
              <span className="home-card-number">{feature.number}</span>
              <h3>{feature.title}</h3>
              <p>{feature.description}</p>
            </article>
          ))}
        </div>
      </section>

      <section className="home-section home-docs-section" aria-labelledby="explore-heading">
        <div className="home-section-heading home-docs-heading">
          <div>
            <span className="home-section-kicker">
              {locale === 'pt-br' ? 'Encontre por onde começar' : 'Find your starting point'}
            </span>
            <h2 id="explore-heading">
              {locale === 'pt-br' ? 'Explore o framework' : 'Explore the framework'}
            </h2>
          </div>
          <Link className="home-text-link" href={docsPath}>
            {locale === 'pt-br' ? 'Ver toda a documentação' : 'Browse all documentation'}{' '}
            <span aria-hidden="true">→</span>
          </Link>
        </div>
        <div className="home-docs-grid">
          {localizedDocumentationSections.map(({ title, description, href, number }) => (
            <Link
              className="home-doc-card"
              href={href.replace('/docs', docsPath)}
              key={title}
            >
              <span className="home-doc-number">{number}</span>
              <span className="home-doc-card-content">
                <strong>{title}</strong>
                <span>{description}</span>
              </span>
              <span className="home-doc-arrow" aria-hidden="true">↗</span>
            </Link>
          ))}
        </div>
      </section>

      <footer className="home-footer">
        <Link className="home-footer-brand" href={localizedHomePath}>
          <Image src={`${assetPrefix}/logo-icon.png`} alt="" width={28} height={28} />
          <span>Cohors</span>
        </Link>
        <span>
          {locale === 'pt-br'
            ? 'Código aberto, feito para criadores de jogos de estratégia.'
            : 'Open source, built for strategy game creators.'}
        </span>
        <a href={githubUrl} target="_blank" rel="noreferrer">
          {locale === 'pt-br' ? 'Código-fonte no GitHub' : 'Source on GitHub'}{' '}
          <span aria-hidden="true">↗</span>
        </a>
      </footer>
    </main>
  );
}

export default async function LocalizedHomePage({
  params,
}: {
  params: Promise<{ lang: 'en' | 'pt-br' }>;
}) {
  const { lang } = await params;
  return <HomePage locale={lang} />;
}
