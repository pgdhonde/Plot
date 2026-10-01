// Explicit icon registry so the bundler only ships the icons we actually use,
// while keeping a convenient string-based <Icon name="..."/> API.
import {
  AlertTriangle, ArrowLeft, ArrowRight, BadgeCheck, Bell, Boxes, Briefcase,
  Cake, Calendar, CalendarClock, Check, CheckCircle2, ChevronDown, ChevronRight,
  ChevronUp, Circle, Clock, Cloud, FileCheck, FileEdit, FileText, FolderPlus,
  Gauge, GitBranch, HeartPulse, Home, KeyRound, Landmark, LayoutDashboard, Link,
  ListChecks, Lock, Menu, Minus, Orbit, PenLine, Phone, PlayCircle, Plus,
  PlusCircle, Receipt, ReceiptText, RefreshCw, Repeat, Route, Scale, Search,
  Share2, ShieldAlert, ShieldCheck, Sparkles, Tag, Trash2, TrendingUp,
  UploadCloud, Users, X, Zap,
  type LucideIcon,
} from "lucide-react";

export const ICONS: Record<string, LucideIcon> = {
  AlertTriangle, ArrowLeft, ArrowRight, BadgeCheck, Bell, Boxes, Briefcase,
  Cake, Calendar, CalendarClock, Check, CheckCircle2, ChevronDown, ChevronRight,
  ChevronUp, Circle, Clock, Cloud, FileCheck, FileEdit, FileText, FolderPlus,
  Gauge, GitBranch, HeartPulse, Home, KeyRound, Landmark, LayoutDashboard, Link,
  ListChecks, Lock, Menu, Minus, Orbit, PenLine, Phone, PlayCircle, Plus,
  PlusCircle, Receipt, ReceiptText, RefreshCw, Repeat, Route, Scale, Search,
  Share2, ShieldAlert, ShieldCheck, Sparkles, Tag, Trash2, TrendingUp,
  UploadCloud, Users, X, Zap,
};

export const FallbackIcon = Circle;
