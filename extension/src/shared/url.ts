const maxUrlLength = 2048;
const maxTitleLength = 300;

export function isCollectableUrl(url: string | null | undefined): url is string {
  if (!url || url.length > maxUrlLength) return false;

  try {
    const parsed = new URL(url);
    return parsed.protocol === 'http:' || parsed.protocol === 'https:';
  } catch {
    return false;
  }
}

export function pageTitle(title: string | null | undefined, url: string): string {
  const trimmed = title?.trim();
  if (trimmed) return trimmed.slice(0, maxTitleLength);

  try {
    return new URL(url).hostname.slice(0, maxTitleLength);
  } catch {
    return url.slice(0, maxTitleLength);
  }
}
