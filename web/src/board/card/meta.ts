// File-type presentation shared by cards, drawer and layers (prototype KIND/BADGE/TICON).
import type { FileType } from '../../bridge/schema';
import type { IconName } from '../icons';

export const BADGE: Record<FileType, string> = {
  folder: '', md: 'md', json: 'json', js: 'js', css: 'css', html: 'html', png: 'img', pdf: 'pdf', canvas: '画板', flow: '图解', txt: 'txt', other: 'file',
};
export const TICON: Record<FileType, IconName> = {
  folder: 'folder', md: 'doc', json: 'braces', js: 'code', css: 'code', html: 'globe', png: 'image', pdf: 'pdf', canvas: 'canvas', flow: 'flow', txt: 'doc', other: 'doc',
};
export const KIND_NAME: Record<FileType, string> = {
  folder: '文件夹', md: 'Markdown 文档', json: 'JSON', js: 'JavaScript', css: 'CSS', html: 'HTML 页面', png: '图片', pdf: 'PDF 文档', canvas: '无限画板', flow: '图解画板', txt: '纯文本', other: '文件',
};
