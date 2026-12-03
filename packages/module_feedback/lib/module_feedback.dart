/// NOMAD customer feedback, complaints and quality management module.
library;

export 'src/ai/feedback_assistant.dart';
export 'src/analytics/quality_analytics.dart';
export 'src/analytics/quality_analytics_page.dart';
export 'src/analytics/quality_report_pdf.dart' show buildQualityReport, qualityReportFileName, saveQualityReport;
export 'src/feedback_home.dart';
export 'src/feedback_models.dart';
export 'src/feedback_permissions.dart';
export 'src/feedback_query.dart';
export 'src/feedback_repository.dart';
export 'src/feedback_service.dart';
export 'src/service_catalog.dart';
export 'src/speech/feedback_dictation.dart';
export 'src/speech/feedback_speech.dart';
export 'src/sqlite_feedback_repository.dart';
