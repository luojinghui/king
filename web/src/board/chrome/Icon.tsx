import { ICONS, type IconName } from '../icons';

export function Icon({ n, cls = '' }: { n: IconName; cls?: string }) {
  return <svg class={`i ${cls}`} viewBox="0 0 24 24" dangerouslySetInnerHTML={{ __html: ICONS[n] }} />;
}
