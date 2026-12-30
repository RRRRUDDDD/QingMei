use zhuma_shared::{
    AfterClassExerciseItem, AiVideoSummary, BusinessType, CourseChapterNode,
    CourseDurationRankBoard, CourseFilterTab, CourseNoteItem, CoursePackageDetail,
    CourseProductType, CourseSummary, LessonPlayInfo, LessonWareItem, OpenCourseFilterOptions,
    OpenCourseQuery, PageResult, RankPeriod, SaveCourseNoteRequest,
};

use crate::client::ZhumaClient;
use crate::error::{ZhumaError, ZhumaResult};

/// My courses, open courses, lesson playback (`getLessonsInfoV3`), wares, AI summary, notes, rank.
pub struct CoursesApi<'a> {
    client: &'a ZhumaClient,
}

impl<'a> CoursesApi<'a> {
    pub(crate) fn new(client: &'a ZhumaClient) -> Self {
        Self { client }
    }

    /// Lists product type tabs in My Courses (`myCourseProductTypeList`).
    pub async fn my_course_types(
        &self,
        business_type: BusinessType,
    ) -> ZhumaResult<Vec<CourseProductType>> {
        let _ = (self.client, business_type);
        unimplemented_api("courses::my_course_types")
    }

    /// Lists the user's enrolled courses (`mycourse`).
    pub async fn my_courses(
        &self,
        business_type: BusinessType,
        tab: CourseFilterTab,
        product_type_id: Option<&str>,
        page_num: u32,
        page_size: u32,
    ) -> ZhumaResult<PageResult<CourseSummary>> {
        let _ = (
            self.client,
            business_type,
            tab,
            product_type_id,
            page_num,
            page_size,
        );
        unimplemented_api("courses::my_courses")
    }

    /// Lists filter options for open courses (including Fashuo categories & teachers).
    pub async fn open_course_filters(
        &self,
        business_type: BusinessType,
    ) -> ZhumaResult<OpenCourseFilterOptions> {
        let _ = (self.client, business_type);
        unimplemented_api("courses::open_course_filters")
    }

    /// Lists open courses matching the given filters.
    pub async fn open_courses(
        &self,
        query: &OpenCourseQuery,
    ) -> ZhumaResult<PageResult<CourseSummary>> {
        let _ = (self.client, query);
        unimplemented_api("courses::open_courses")
    }

    /// Fetches course package overview and chapter catalog (`coursePackage`).
    pub async fn package_detail(&self, package_id: &str) -> ZhumaResult<CoursePackageDetail> {
        let _ = (self.client, package_id);
        unimplemented_api("courses::package_detail")
    }

    /// Fetches main and sub video tree nodes (`queryMainVideo` / `querySubVideo`).
    pub async fn video_tree(
        &self,
        package_id: &str,
        parent_id: Option<&str>,
    ) -> ZhumaResult<Vec<CourseChapterNode>> {
        let _ = (self.client, package_id, parent_id);
        unimplemented_api("courses::video_tree")
    }

    /// Fetches official TCPlayer playback parameters (`getLessonsInfoV3`).
    pub async fn lesson_play_info(&self, lesson_id: &str) -> ZhumaResult<LessonPlayInfo> {
        let _ = (self.client, lesson_id);
        unimplemented_api("courses::lesson_play_info")
    }

    /// Lists downloadable handouts / PDF wares (`getLessonWareListV2`).
    pub async fn lesson_wares(&self, lesson_id: &str) -> ZhumaResult<Vec<LessonWareItem>> {
        let _ = (self.client, lesson_id);
        unimplemented_api("courses::lesson_wares")
    }

    /// Fetches AI video summary and knowledge nodes (`video/summery/node/{fileId}`).
    pub async fn ai_video_summary(&self, file_id: &str) -> ZhumaResult<AiVideoSummary> {
        let _ = (self.client, file_id);
        unimplemented_api("courses::ai_video_summary")
    }

    /// Lists after-class exercises for a lesson (`getAfterClassExercises`).
    pub async fn after_class_exercises(
        &self,
        lesson_id: &str,
    ) -> ZhumaResult<Vec<AfterClassExerciseItem>> {
        let _ = (self.client, lesson_id);
        unimplemented_api("courses::after_class_exercises")
    }

    /// Lists course notes (`mynote/one`, `mynote/my/note/list/productspec`).
    pub async fn course_notes(
        &self,
        course_id: Option<&str>,
        lesson_id: Option<&str>,
        page_num: u32,
        page_size: u32,
    ) -> ZhumaResult<PageResult<CourseNoteItem>> {
        let _ = (self.client, course_id, lesson_id, page_num, page_size);
        unimplemented_api("courses::course_notes")
    }

    /// Saves a course note.
    pub async fn save_course_note(
        &self,
        request: &SaveCourseNoteRequest,
    ) -> ZhumaResult<CourseNoteItem> {
        let _ = (self.client, request);
        unimplemented_api("courses::save_course_note")
    }

    /// Fetches the course play duration rank leaderboard (`course/duration/rank`).
    pub async fn duration_rank(&self, period: RankPeriod) -> ZhumaResult<CourseDurationRankBoard> {
        let _ = (self.client, period);
        unimplemented_api("courses::duration_rank")
    }
}

fn unimplemented_api<T>(name: &str) -> ZhumaResult<T> {
    Err(ZhumaError::Api {
        status: 501,
        code: Some("NOT_IMPLEMENTED".into()),
        message: format!("{name} will be implemented in Stage 2"),
        trace_id: None,
    })
}
