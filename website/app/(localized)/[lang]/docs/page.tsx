import Link from 'next/link';

export default async function DocumentationIndex({
  params,
}: {
  params: Promise<{ lang: string }>;
}) {
  const { lang } = await params;
  const isPortuguese = lang === 'pt-br';
  const docsPrefix = `/${lang}/docs`;
  const sections = isPortuguese
    ? [
        { title: 'Primeiros passos', description: 'Requisitos, estado do projeto e como executar a demonstração.', href: '/getting-started', label: 'Comece aqui' },
        { title: 'Arquitetura', description: 'Módulos, IDs de entidade, eventos, 2D/3D e camadas de linguagem.', href: '/architecture', label: 'Design' },
        { title: 'Demonstrações', description: 'Cenas técnicas que mostram cada recurso em 2D e 3D.', href: '/demos', label: 'Demonstrações' },
        { title: 'Roteiro', description: 'Marcos até a primeira versão e o estado atual.', href: '/roadmap', label: 'Planejamento' },
        { title: 'Estado do protótipo', description: 'O que existe hoje e qual marco substitui cada parte.', href: '/prototype-status', label: 'Protótipo' },
      ]
    : [
        { title: 'Get started', description: 'Requirements, project status, and how to run the demo.', href: '/getting-started', label: 'Start here' },
        { title: 'Architecture', description: 'Modules, entity IDs, events, 2D/3D, and language tiers.', href: '/architecture', label: 'Design' },
        { title: 'Demos', description: 'Technical scenes that show each feature in 2D and 3D.', href: '/demos', label: 'Demos' },
        { title: 'Roadmap', description: 'Milestones to the first release and where we are now.', href: '/roadmap', label: 'Planning' },
        { title: 'Prototype status', description: 'What exists today and which milestone replaces each part.', href: '/prototype-status', label: 'Prototype' },
      ];
  return (
    <main className="mx-auto max-w-5xl px-6 py-12 md:py-16">
      <span className="text-sm font-semibold uppercase tracking-[0.14em] text-blue-700 dark:text-blue-300">
        {isPortuguese ? 'Documentação para clientes' : 'Customer documentation'}
      </span>
      <h1 className="mt-3 text-4xl font-bold tracking-tight">
        {isPortuguese ? 'Construa seu jogo de estratégia, sistema por sistema.' : 'Build your strategy game, system by system.'}
      </h1>
      <p className="mt-4 max-w-2xl text-lg leading-8 text-fd-muted-foreground">
        {isPortuguese
          ? (
            <>
              Entenda o design do framework, o estado atual e o que vem a seguir.
              Estes guias são mantidos no site; a pasta <code>docs/</code> do repositório
              é reservada a notas de desenvolvimento.
            </>
          )
          : 'Understand the framework’s design, its current state, and what comes next. These guides are maintained with the website; the repository’s docs/ directory is reserved for development notes and planning.'}
      </p>
      <div className="mt-8 rounded-xl border border-blue-200 bg-blue-50 p-5 text-sm leading-6 text-slate-800 dark:border-blue-900 dark:bg-blue-950/40 dark:text-blue-100">
        {isPortuguese ? 'O Cohors ainda não foi lançado e o código atual é um protótipo. Consulte as' : 'Cohors is not released yet and the current code is a prototype. Check the'}
        <a
          className="mx-1 font-semibold underline underline-offset-4"
          href="https://github.com/rluders/cohors/issues"
        >
          {isPortuguese ? 'issues abertas' : 'open issues'}
        </a>
        {isPortuguese ? 'antes de depender de um recurso em produção.' : 'before depending on a feature in production.'}
      </div>
      <div className="mt-10 grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
        {sections.map((section) => (
          <Link
            className="group rounded-xl border border-fd-border bg-fd-card p-5 transition-colors hover:border-blue-500"
            href={`${docsPrefix}${section.href}`}
            key={section.href}
          >
            <span className="text-xs font-bold uppercase tracking-[0.12em] text-blue-700 dark:text-blue-300">
              {section.label}
            </span>
            <h2 className="mt-3 text-lg font-semibold tracking-tight">{section.title}</h2>
            <p className="mt-2 text-sm leading-6 text-fd-muted-foreground">{section.description}</p>
            <span className="mt-5 inline-block text-sm font-semibold text-blue-700 dark:text-blue-300">
              {isPortuguese ? 'Explorar' : 'Explore'} <span aria-hidden="true">→</span>
            </span>
          </Link>
        ))}
      </div>
    </main>
  );
}
