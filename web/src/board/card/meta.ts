// File-type presentation shared by cards, drawer and layers (prototype KIND/BADGE/TICON).
import type { FileType } from '../../bridge/schema';
import type { IconName } from '../icons';
import { tr } from '../../shared/i18n';

export const BADGE: Record<FileType, string> = {
  folder: '', md: 'md', json: 'json', js: 'js', css: 'css', html: 'html', png: 'img', pdf: 'pdf', canvas: tr('Board', '画板'), flow: tr('Diagram', '图解'), txt: 'txt', other: 'file',
};
export const TICON: Record<FileType, IconName> = {
  folder: 'folder', md: 'doc', json: 'braces', js: 'code', css: 'code', html: 'globe', png: 'image', pdf: 'pdf', canvas: 'canvas', flow: 'flow', txt: 'doc', other: 'doc',
};
export const KIND_NAME: Record<FileType, string> = {
  folder: tr('Folder', '文件夹'), md: tr('MD Document', 'Markdown 文档'), json: 'JSON', js: 'JavaScript', css: 'CSS', html: tr('HTML Page', 'HTML 页面'), png: tr('Image', '图片'), pdf: tr('PDF', 'PDF 文档'), canvas: tr('Canvas', '无限画板'), flow: tr('Diagram', '图解画板'), txt: tr('Text', '纯文本'), other: tr('File', '文件'),
};
