import type { Metadata } from 'next';
import { notFound } from 'next/navigation';
import defaultMdxComponents, { createRelativeLink } from 'fumadocs-ui/mdx';
import { File, Files, Folder } from 'fumadocs-ui/components/files';
import { Step, Steps } from 'fumadocs-ui/components/steps';
import { Tab, Tabs } from 'fumadocs-ui/components/tabs';
import { DocsBody, DocsDescription, DocsPage, DocsTitle } from 'fumadocs-ui/page';
import { Mermaid } from '@/components/mdx/mermaid';
import {
  Box,
  Boundary,
  Diagram,
  Flow,
  LayerStack,
  Legend,
  Status,
  Tier,
} from '@/components/mdx/diagrams';
import { getPageImageUrl, source } from '@/lib/source';

export async function DocumentationPage({
  lang,
  slug,
}: {
  lang: string;
  slug: string[];
}) {
  const page = source.getPage(slug, lang);
  if (!page) notFound();

  const MDX = page.data.body;

  return (
    <DocsPage full={page.data.full}>
      <DocsTitle>{page.data.title}</DocsTitle>
      {page.data.description && <DocsDescription>{page.data.description}</DocsDescription>}
      <DocsBody>
        <MDX
          components={{
            ...defaultMdxComponents,
            a: createRelativeLink(source, page),
            Mermaid,
            Files,
            Folder,
            File,
            Steps,
            Step,
            Tabs,
            Tab,
            Box,
            Boundary,
            Diagram,
            Flow,
            LayerStack,
            Legend,
            Status,
            Tier,
          }}
        />
      </DocsBody>
    </DocsPage>
  );
}

export async function getDocumentationMetadata(
  lang: string,
  slug: string[],
): Promise<Metadata> {
  const page = source.getPage(slug, lang);
  if (!page) notFound();

  return {
    title: page.data.title,
    description: page.data.description,
    openGraph: {
      images: [getPageImageUrl(lang, page.slugs)],
    },
  };
}
