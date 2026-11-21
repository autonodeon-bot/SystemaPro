from sqlalchemy import Column, String, Integer, Date, DateTime, Text, JSON, ForeignKey, Numeric, Boolean, UniqueConstraint
from sqlalchemy.dialects.postgresql import UUID, JSONB
from sqlalchemy.sql import func
import uuid
from database import Base

class EquipmentType(Base):
    """Типы оборудования"""
    __tablename__ = "equipment_types"
    
    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    name = Column(String(255), nullable=False)
    description = Column(Text)
    code = Column(String(50), unique=True)
    is_active = Column(Boolean, default=True, server_default='true')

class Enterprise(Base):
    """Предприятия"""
    __tablename__ = "enterprises"
    
    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    name = Column(String(255), nullable=False)
    code = Column(String(50), unique=True)  # Код предприятия
    description = Column(Text)
    client_id = Column(UUID(as_uuid=True), ForeignKey("clients.id"), nullable=True, index=True)
    director = Column(String(255))
    phone = Column(String(50))
    email = Column(String(255))
    legal_address = Column(String(500))
    is_active = Column(Boolean, default=True, server_default='true')
    created_at = Column(DateTime(timezone=True), server_default=func.now())
    updated_at = Column(DateTime(timezone=True), onupdate=func.now())

class Branch(Base):
    """Филиалы"""
    __tablename__ = "branches"
    
    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    enterprise_id = Column(UUID(as_uuid=True), ForeignKey("enterprises.id"), nullable=False, index=True)
    name = Column(String(255), nullable=False)
    code = Column(String(50))  # Код филиала
    description = Column(Text)
    is_active = Column(Boolean, default=True, server_default='true')
    created_at = Column(DateTime(timezone=True), server_default=func.now())
    updated_at = Column(DateTime(timezone=True), onupdate=func.now())

class Workshop(Base):
    """Цеха"""
    __tablename__ = "workshops"
    
    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    branch_id = Column(UUID(as_uuid=True), ForeignKey("branches.id"), nullable=False, index=True)
    name = Column(String(255), nullable=False)
    code = Column(String(50))  # Код цеха
    description = Column(Text)
    is_active = Column(Boolean, default=True, server_default='true')
    created_at = Column(DateTime(timezone=True), server_default=func.now())
    updated_at = Column(DateTime(timezone=True), onupdate=func.now())

class OPO(Base):
    """ОПО (Опасные производственные объекты)"""
    __tablename__ = "opos"
    
    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    enterprise_id = Column(UUID(as_uuid=True), ForeignKey("enterprises.id"), nullable=True, index=True)
    branch_id = Column(UUID(as_uuid=True), ForeignKey("branches.id"), nullable=True, index=True)
    workshop_id = Column(UUID(as_uuid=True), ForeignKey("workshops.id"), nullable=True, index=True)
    name = Column(String(255), nullable=False)
    code = Column(String(100))  # Код ОПО
    description = Column(Text)
    registration_number = Column(String(100))  # Регистрационный номер в реестре ОПО
    hazard_class = Column(String(50))  # Класс опасности
    survey_data = Column(JSONB)  # Данные опросного листа ОПО (вопросы 1-9)
    is_active = Column(Boolean, default=True, server_default='true')
    created_at = Column(DateTime(timezone=True), server_default=func.now())
    updated_at = Column(DateTime(timezone=True), onupdate=func.now())

class Equipment(Base):
    """Оборудование"""
    __tablename__ = "equipment"
    
    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    equipment_code = Column(String(100), unique=True, nullable=True, index=True)  # Уникальный код (EQ-...)
    type_id = Column(UUID(as_uuid=True), ForeignKey("equipment_types.id"))
    workshop_id = Column(UUID(as_uuid=True), ForeignKey("workshops.id"), nullable=True, index=True)  # Связь с цехом
    opo_id = Column(UUID(as_uuid=True), ForeignKey("opos.id"), nullable=True, index=True)  # Связь с ОПО
    name = Column(String(255), nullable=False)
    serial_number = Column(String(100))
    location = Column(String(255), nullable=True)
    manufacturer = Column(String(255))
    model = Column(String(255))
    commissioning_date = Column(Date)
    attributes = Column(JSONB)  # Дополнительные атрибуты в формате JSON
    is_active = Column(Boolean, default=True, server_default='true')
    created_at = Column(DateTime(timezone=True), server_default=func.now())
    updated_at = Column(DateTime(timezone=True), onupdate=func.now())

class EquipmentResource(Base):
    """Ресурс оборудования (остаточный ресурс, продление)"""
    __tablename__ = "equipment_resources"
    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    equipment_id = Column(UUID(as_uuid=True), ForeignKey("equipment.id", ondelete="CASCADE"), nullable=True, index=True)
    remaining_resource_years = Column(Numeric(10, 2), nullable=True)
    resource_end_date = Column(Date, nullable=True)
    extension_years = Column(Numeric(10, 2), nullable=True)
    extension_date = Column(Date, nullable=True)
    calculation_method = Column(String(100), nullable=True)
    calculation_data = Column(JSONB, nullable=True)
    document_number = Column(String(100), nullable=True)
    status = Column(String(50), default="ACTIVE")
    resource_type = Column(String(50), nullable=True)
    current_value = Column(Numeric(15, 4), nullable=True)
    limit_value = Column(Numeric(15, 4), nullable=True)
    unit = Column(String(50), nullable=True)
    last_updated = Column(DateTime(timezone=True), nullable=True)
    created_at = Column(DateTime(timezone=True), server_default=func.now())
    updated_at = Column(DateTime(timezone=True), onupdate=func.now())

class PipelineSegment(Base):
    """Сегменты трубопроводов"""
    __tablename__ = "pipeline_segments"
    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    equipment_id = Column(UUID(as_uuid=True), ForeignKey("equipment.id", ondelete="CASCADE"), nullable=True, index=True)
    name = Column(String(255))
    segment_type = Column(String(50))
    corrosion_rate = Column(Numeric(10, 4), nullable=True)
    thickness = Column(Numeric(10, 2), nullable=True)
    last_inspection_date = Column(Date, nullable=True)
    remaining_life = Column(Numeric(10, 2), nullable=True)
    created_at = Column(DateTime(timezone=True), server_default=func.now())
    updated_at = Column(DateTime(timezone=True), onupdate=func.now())

class Client(Base):
    """Клиенты"""
    __tablename__ = "clients"
    
    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    name = Column(String(255), nullable=False)
    inn = Column(String(20))
    address = Column(Text)
    contact_person = Column(String(255))
    phone = Column(String(50))
    email = Column(String(255))
    created_at = Column(DateTime(timezone=True), server_default=func.now())
    updated_at = Column(DateTime(timezone=True), onupdate=func.now())

class Project(Base):
    """Проекты"""
    __tablename__ = "projects"
    
    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    client_id = Column(UUID(as_uuid=True), ForeignKey("clients.id"))
    name = Column(String(255), nullable=False)
    description = Column(Text)
    start_date = Column(Date)
    end_date = Column(Date)
    deadline = Column(Date)  # Дедлайн проекта
    budget = Column(Numeric(15, 2))  # Бюджет проекта
    status = Column(String(50), default="PLANNED")  # PLANNED, IN_PROGRESS, COMPLETED, CANCELLED
    created_at = Column(DateTime(timezone=True), server_default=func.now())
    updated_at = Column(DateTime(timezone=True), onupdate=func.now())


class ProjectInvoice(Base):
    """Счета на оплату, привязанные к проекту (биллинг)."""
    __tablename__ = "project_invoices"

    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    project_id = Column(UUID(as_uuid=True), ForeignKey("projects.id", ondelete="CASCADE"), nullable=False, index=True)
    invoice_number = Column(String(100), nullable=True)
    amount = Column(Numeric(15, 2), nullable=False)
    currency = Column(String(10), nullable=False, default="RUB", server_default="RUB")
    status = Column(String(30), nullable=False, default="DRAFT", server_default="DRAFT")
    issued_date = Column(Date, nullable=True)
    due_date = Column(Date, nullable=True)
    paid_date = Column(Date, nullable=True)
    description = Column(Text, nullable=True)
    created_at = Column(DateTime(timezone=True), server_default=func.now())
    updated_at = Column(DateTime(timezone=True), onupdate=func.now())


class ProjectInvoicePayment(Base):
    """Факт оплаты по счёту (может быть несколько платежей на один счёт)."""
    __tablename__ = "project_invoice_payments"

    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    invoice_id = Column(UUID(as_uuid=True), ForeignKey("project_invoices.id", ondelete="CASCADE"), nullable=False, index=True)
    amount = Column(Numeric(15, 2), nullable=False)
    payment_date = Column(Date, nullable=False)
    note = Column(Text, nullable=True)
    created_at = Column(DateTime(timezone=True), server_default=func.now())


class ProjectContract(Base):
    """Договоры с заказчиком по проекту (биллинг)."""
    __tablename__ = "project_contracts"

    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    project_id = Column(UUID(as_uuid=True), ForeignKey("projects.id", ondelete="CASCADE"), nullable=False, index=True)
    contract_number = Column(String(100), nullable=True)
    title = Column(String(500), nullable=True)
    signed_date = Column(Date, nullable=True)
    end_date = Column(Date, nullable=True)
    amount = Column(Numeric(15, 2), nullable=True)
    status = Column(String(30), nullable=False, default="ACTIVE", server_default="ACTIVE")
    notes = Column(Text, nullable=True)
    created_at = Column(DateTime(timezone=True), server_default=func.now())
    updated_at = Column(DateTime(timezone=True), onupdate=func.now())


class Engineer(Base):
    """Инженеры"""
    __tablename__ = "engineers"
    
    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    full_name = Column(String(255), nullable=False)
    position = Column(String(255))
    phone = Column(String(50))
    email = Column(String(255))
    qualifications = Column(JSONB)  # Квалификации и сертификаты
    equipment_types = Column(JSONB)  # Типы оборудования, с которыми работает
    is_active = Column(Boolean, default=True, server_default='true')
    created_at = Column(DateTime(timezone=True), server_default=func.now())
    updated_at = Column(DateTime(timezone=True), onupdate=func.now())

class Certification(Base):
    """Сертификаты инженеров"""
    __tablename__ = "certifications"
    
    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    engineer_id = Column(UUID(as_uuid=True), ForeignKey("engineers.id"), nullable=False)
    certification_type = Column(String(100))  # Тип сертификата
    certificate_number = Column(String(100))  # Номер сертификата
    method_code = Column(String(50), nullable=True)  # Код метода НК (ВИК, УЗК, ПВК и т.д.)
    certification_area = Column(String(255), nullable=True)  # одна область (устаревшее, для совместимости)
    certification_areas = Column(JSONB, nullable=True)  # список областей аттестации (до 10 и более)
    equipment_type_id = Column(UUID(as_uuid=True), ForeignKey("equipment_types.id"), nullable=True)  # Тип оборудования
    issue_date = Column(Date)
    expiry_date = Column(Date)
    issuing_organization = Column(String(255))  # Организация, выдавшая сертификат
    document_number = Column(String(100))  # Номер документа о продлении
    document_date = Column(Date)
    # Скан/файл подтверждения (фото/PDF)
    scan_file_path = Column(String(500), nullable=True)
    scan_file_name = Column(String(255), nullable=True)
    scan_file_size = Column(Integer, nullable=True)
    scan_mime_type = Column(String(100), nullable=True)
    is_active = Column(Boolean, default=True, server_default='true')
    created_at = Column(DateTime(timezone=True), server_default=func.now())
    updated_at = Column(DateTime(timezone=True), onupdate=func.now())

class RegulatoryDocument(Base):
    """Нормативные документы"""
    __tablename__ = "regulatory_documents"
    
    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    document_type = Column(String(50))  # GOST, RD, FNP, etc.
    number = Column(String(100))  # Номер документа (ГОСТ 14249-89)
    name = Column(String(500), nullable=False)
    description = Column(Text)
    content = Column(Text)  # Текст документа или путь к файлу
    file_path = Column(String(500))  # Путь к файлу документа
    equipment_types = Column(JSONB)  # Типы оборудования, к которым относится
    requirements = Column(JSONB)  # Требования из документа
    effective_date = Column(Date)
    expiry_date = Column(Date)
    is_active = Column(Boolean, default=True, server_default='true')
    created_at = Column(DateTime(timezone=True), server_default=func.now())
    updated_at = Column(DateTime(timezone=True), onupdate=func.now())

class User(Base):
    """Пользователи системы"""
    __tablename__ = "users"
    
    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    username = Column(String(100), unique=True, nullable=False, index=True)
    password_hash = Column(String(255), nullable=False)
    session_version = Column(Integer, default=0, server_default='0', nullable=False)
    email = Column(String(255))
    full_name = Column(String(255))
    role = Column(String(50), default="engineer")  # admin, chief_operator, engineer
    engineer_id = Column(UUID(as_uuid=True), ForeignKey("engineers.id"), nullable=True)
    client_id = Column(UUID(as_uuid=True), ForeignKey("clients.id"), nullable=True)
    permissions = Column(JSONB)  # Дополнительные права доступа
    is_active = Column(Boolean, default=True, server_default='true')
    last_login = Column(DateTime(timezone=True))
    # 2FA TOTP (S1: Security)
    totp_secret = Column(String(64), nullable=True)
    totp_enabled = Column(Boolean, default=False, server_default='false', nullable=False)
    totp_recovery_codes = Column(JSONB, nullable=True)  # хэшированные sha256
    # Счётчик провалов — для временной блокировки
    failed_login_count = Column(Integer, default=0, nullable=False, server_default='0')
    locked_until = Column(DateTime(timezone=True), nullable=True)
    created_at = Column(DateTime(timezone=True), server_default=func.now())
    updated_at = Column(DateTime(timezone=True), onupdate=func.now())

class VesselEditorAsset(Base):
    __tablename__ = 'vessel_editor_assets'
    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    kind = Column(String(20), nullable=False)
    inspection_id = Column(UUID(as_uuid=True), ForeignKey('inspections.id', ondelete='CASCADE'), nullable=True)
    owner_user_id = Column(UUID(as_uuid=True), ForeignKey('users.id', ondelete='SET NULL'), nullable=True)
    model_id = Column(String(120), nullable=False)
    revision = Column(Integer, nullable=False, default=0)
    fingerprint = Column(String(64), nullable=False)
    name = Column(String(200), nullable=False)
    snapshot = Column(JSONB, nullable=False)
    created_at = Column(DateTime(timezone=True), server_default=func.now(), nullable=False)
    __table_args__ = (UniqueConstraint('inspection_id','model_id','revision','fingerprint',name='uq_vessel_revision'),)


class HierarchyEngineerAssignment(Base):
    """Назначения инженеров по иерархии (предприятие / филиал / цех / тип оборудования / оборудование)"""
    __tablename__ = "hierarchy_engineer_assignments"

    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    user_id = Column(UUID(as_uuid=True), ForeignKey("users.id"), nullable=False, index=True)
    enterprise_id = Column(UUID(as_uuid=True), ForeignKey("enterprises.id"), nullable=True, index=True)
    branch_id = Column(UUID(as_uuid=True), ForeignKey("branches.id"), nullable=True, index=True)
    workshop_id = Column(UUID(as_uuid=True), ForeignKey("workshops.id"), nullable=True, index=True)
    equipment_type_id = Column(UUID(as_uuid=True), ForeignKey("equipment_types.id"), nullable=True, index=True)
    equipment_id = Column(UUID(as_uuid=True), ForeignKey("equipment.id"), nullable=True, index=True)
    granted_by = Column(UUID(as_uuid=True), ForeignKey("users.id"), nullable=True)
    granted_at = Column(DateTime(timezone=True), nullable=True)
    expires_at = Column(DateTime(timezone=True), nullable=True)
    is_active = Column(Boolean, default=True, server_default='true')

class Assignment(Base):
    """Задания на обследование"""
    __tablename__ = "assignments"
    
    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    project_id = Column(UUID(as_uuid=True), ForeignKey("projects.id"), nullable=True, index=True)
    equipment_id = Column(UUID(as_uuid=True), ForeignKey("equipment.id", ondelete="RESTRICT"), nullable=False, index=True)
    assigned_to = Column(UUID(as_uuid=True), ForeignKey("users.id", ondelete="RESTRICT"), nullable=False, index=True)
    assigned_by = Column(UUID(as_uuid=True), ForeignKey("users.id"), nullable=True)
    assignment_type = Column(String(50), default="DIAGNOSTICS")  # DIAGNOSTICS, EXPERTISE, INSPECTION, CHTO, PTO, NVO, NVO_GI
    due_date = Column(Date)
    priority = Column(String(20), default="NORMAL")  # LOW, NORMAL, HIGH, URGENT
    status = Column(String(50), default="PENDING")  # PENDING, IN_PROGRESS, COMPLETED, CANCELLED
    description = Column(Text)
    completed_at = Column(DateTime(timezone=True), nullable=True)
    created_at = Column(DateTime(timezone=True), server_default=func.now())
    updated_at = Column(DateTime(timezone=True), onupdate=func.now())
    # Обязательный шаблон протокола из конструктора (TEXT id в protocol_templates)
    protocol_template_id = Column(String(64), nullable=True, index=True)
    # Форма ТО из каталога «Приложение_форма ТО» (to-1, to-13, …)
    report_form_id = Column(String(32), nullable=True, index=True)
    ndt_method_codes = Column(JSONB, nullable=True)  # ['UZT','VIK','UZK',...]
    # Данные для титула/разд.1–2 официальной формы ТО (при выдаче задания)
    contract_number = Column(String(128), nullable=True)
    contract_date = Column(String(32), nullable=True)
    work_period_from = Column(String(32), nullable=True)
    work_period_to = Column(String(32), nullable=True)
    work_basis = Column(Text, nullable=True)
    tech_card_number = Column(String(128), nullable=True)
    # Файл схемы контроля / техкарты, приложенный к заданию (альтернатива
    # редактируемой библиотеке схем — оператор прикладывает готовую схему/техкарту)
    tech_card_file_path = Column(String(500), nullable=True)
    tech_card_file_name = Column(String(255), nullable=True)

class Inspection(Base):
    """Обследования/инспекции оборудования"""
    __tablename__ = "inspections"
    
    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    project_id = Column(UUID(as_uuid=True), ForeignKey("projects.id"), nullable=True, index=True)
    equipment_id = Column(UUID(as_uuid=True), ForeignKey("equipment.id", ondelete="RESTRICT"), nullable=False, index=True)
    assignment_id = Column(UUID(as_uuid=True), ForeignKey("assignments.id"), nullable=True, index=True)
    questionnaire_id = Column(UUID(as_uuid=True), ForeignKey("questionnaires.id"), nullable=True, index=True)
    # inspector_id и performed_by указывают на одного пользователя.
    # performed_by — основное поле. inspector_id сохраняется для обратной совместимости.
    inspector_id = Column(UUID(as_uuid=True), ForeignKey("users.id"), nullable=True)
    date_performed = Column(DateTime(timezone=True))
    performed_by = Column(UUID(as_uuid=True), ForeignKey("users.id"), nullable=True)
    inspection_type = Column(String(50), nullable=True, index=True)  # QUESTIONNAIRE, NDT, VISUAL, EXPERTISE
    inspection_method = Column(String(50), nullable=True, index=True)  # УЗК, ВИК, ПВК и т.д.
    inspection_category = Column(String(100), nullable=True, index=True)  # Произвольная категория группировки
    status = Column(String(50), default="DRAFT")  # DRAFT, SIGNED, SUBMITTED, COMPLETED
    conclusion = Column(Text)
    data = Column(JSONB)  # Данные обследования в формате JSON
    gps_coordinates = Column(JSONB)  # GPS координаты места обследования
    is_archived = Column(Boolean, default=False, nullable=False)
    # П.5.1 — Soft-delete: запись помечается как удалённая, физически удаляется не ранее чем через 30 дней
    is_deleted  = Column(Boolean, default=False, nullable=False, index=True)
    deleted_at  = Column(DateTime(timezone=True), nullable=True)
    deleted_by  = Column(UUID(as_uuid=True), ForeignKey("users.id"), nullable=True)
    created_by = Column(UUID(as_uuid=True), ForeignKey("users.id"), nullable=True)
    updated_by = Column(UUID(as_uuid=True), ForeignKey("users.id"), nullable=True)
    created_at = Column(DateTime(timezone=True), server_default=func.now())
    updated_at = Column(DateTime(timezone=True), onupdate=func.now())

class InspectionHistory(Base):
    """История обследований оборудования (QUESTIONNAIRE, NDT, VISUAL, EXPERTISE)"""
    __tablename__ = "inspection_history"

    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    equipment_id = Column(UUID(as_uuid=True), ForeignKey("equipment.id", ondelete="CASCADE"), nullable=False, index=True)
    assignment_id = Column(UUID(as_uuid=True), ForeignKey("assignments.id", ondelete="SET NULL"), nullable=True, index=True)
    inspection_type = Column(String(50), nullable=False)
    inspector_id = Column(UUID(as_uuid=True), ForeignKey("users.id"), nullable=True)
    inspection_date = Column(DateTime(timezone=True), nullable=False)
    data = Column(JSONB, default={}, nullable=False)
    conclusion = Column(Text)
    next_inspection_date = Column(Date, nullable=True)
    status = Column(String(50), default="DRAFT")
    report_path = Column(String(500), nullable=True)
    word_report_path = Column(String(500), nullable=True)
    created_at = Column(DateTime(timezone=True), server_default=func.now())
    updated_at = Column(DateTime(timezone=True), onupdate=func.now())

class RepairJournal(Base):
    """Журнал ремонта оборудования"""
    __tablename__ = "repair_journal"

    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    equipment_id = Column(UUID(as_uuid=True), ForeignKey("equipment.id", ondelete="CASCADE"), nullable=False, index=True)
    repair_date = Column(DateTime(timezone=True), nullable=False)
    repair_type = Column(String(100), nullable=False)
    description = Column(Text, nullable=False)
    performed_by = Column(UUID(as_uuid=True), ForeignKey("users.id"), nullable=True)
    cost = Column(Numeric(15, 2), nullable=True)
    documents = Column(JSONB, default=[])
    created_at = Column(DateTime(timezone=True), server_default=func.now())
    updated_at = Column(DateTime(timezone=True), onupdate=func.now())

class ReportTemplate(Base):
    """Шаблоны отчетов"""
    __tablename__ = "report_templates"
    
    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    name = Column(String(255), nullable=False)
    description = Column(Text)
    template_type = Column(String(50))  # TECHNICAL, EXPERTISE
    client_id = Column(UUID(as_uuid=True), ForeignKey("clients.id"), nullable=True)  # Шаблон для конкретного клиента
    template_config = Column(JSONB)  # Конфигурация шаблона (какие разделы включать, стили и т.д.)
    is_default = Column(Boolean, default=False)
    is_active = Column(Boolean, default=True, server_default='true')
    created_by = Column(UUID(as_uuid=True), ForeignKey("users.id"), nullable=True)
    created_at = Column(DateTime(timezone=True), server_default=func.now())
    updated_at = Column(DateTime(timezone=True), onupdate=func.now())

class Report(Base):
    """Отчеты"""
    __tablename__ = "reports"
    
    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    inspection_id = Column(UUID(as_uuid=True), ForeignKey("inspections.id", ondelete="SET NULL"), nullable=True, index=True)
    report_type = Column(String(50))  # TECHNICAL, EXPERTISE
    report_number = Column(String(100), nullable=True, unique=True, index=True)  # Автоматический номер отчета
    registration_number = Column(String(100), nullable=True, unique=True, index=True)  # Регистрационный номер
    file_path = Column(String(500))
    file_size = Column(Integer, default=0)
    word_file_path = Column(String(500), nullable=True)
    word_file_size = Column(Integer, default=0)
    excel_file_path = Column(String(500), nullable=True)  # Путь к Excel файлу
    xml_file_path = Column(String(500), nullable=True)  # Путь к XML файлу
    json_file_path = Column(String(500), nullable=True)  # Путь к JSON файлу
    template_id = Column(UUID(as_uuid=True), ForeignKey("report_templates.id"), nullable=True)  # Шаблон отчета
    is_signed = Column(Boolean, default=False)  # Подписан ли отчет
    signed_at = Column(DateTime(timezone=True), nullable=True)  # Дата подписания
    signed_by = Column(UUID(as_uuid=True), ForeignKey("users.id"), nullable=True)  # Кто подписал
    created_by = Column(UUID(as_uuid=True), ForeignKey("users.id"), nullable=True)
    is_archived = Column(Boolean, default=False, nullable=False)
    created_at = Column(DateTime(timezone=True), server_default=func.now())
    updated_at = Column(DateTime(timezone=True), onupdate=func.now())

class Questionnaire(Base):
    """Опросные листы для диагностики оборудования"""
    __tablename__ = "questionnaires"
    
    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    equipment_id = Column(UUID(as_uuid=True), ForeignKey("equipment.id", ondelete="RESTRICT"), nullable=False, index=True)
    assignment_id = Column(UUID(as_uuid=True), ForeignKey("assignments.id"), nullable=True, index=True)
    date_performed = Column(DateTime(timezone=True))
    performed_by = Column(UUID(as_uuid=True), ForeignKey("users.id"), nullable=True)
    status = Column(String(50), default="DRAFT")  # DRAFT, SIGNED, SUBMITTED
    data = Column(JSONB)  # Данные опросного листа в формате JSON
    created_by = Column(UUID(as_uuid=True), ForeignKey("users.id"), nullable=True)
    updated_by = Column(UUID(as_uuid=True), ForeignKey("users.id"), nullable=True)
    created_at = Column(DateTime(timezone=True), server_default=func.now())
    updated_at = Column(DateTime(timezone=True), onupdate=func.now())

class QuestionnaireDocumentFile(Base):
    """Файлы документов опросных листов (сканы, PDF по номеру документа)"""
    __tablename__ = "questionnaire_document_files"

    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    questionnaire_id = Column(UUID(as_uuid=True), ForeignKey("questionnaires.id", ondelete="CASCADE"), nullable=False, index=True)
    document_number = Column(String(100), nullable=False, index=True)
    file_name = Column(String(255), nullable=True)
    file_path = Column(String(500), nullable=False)
    file_size = Column(Integer, default=0)
    file_type = Column(String(50), nullable=True)  # image, application
    mime_type = Column(String(100), nullable=True)
    uploaded_by = Column(UUID(as_uuid=True), ForeignKey("users.id"), nullable=True)
    created_at = Column(DateTime(timezone=True), server_default=func.now())
    updated_at = Column(DateTime(timezone=True), onupdate=func.now())

class NDTMethod(Base):
    """Методы неразрушающего контроля"""
    __tablename__ = "ndt_methods"
    
    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    # Источник/контекст метода НК:
    # - questionnaire_id: методы НК, добавленные к опросному листу (историческая логика)
    # - inspection_id: методы НК, добавленные к обследованию/инспекции (новая логика)
    questionnaire_id = Column(UUID(as_uuid=True), ForeignKey("questionnaires.id", ondelete="CASCADE"), nullable=True, index=True)
    inspection_id = Column(UUID(as_uuid=True), ForeignKey("inspections.id", ondelete="SET NULL"), nullable=True, index=True)
    equipment_id = Column(UUID(as_uuid=True), ForeignKey("equipment.id"), nullable=False)
    method_code = Column(String(50))  # Код метода (УЗК, ВИК, ПВК и т.д.)
    method_name = Column(String(255))  # Название метода
    is_performed = Column(Integer, default=0)  # Выполнен ли метод
    standard = Column(String(255))  # Стандарт (ГОСТ, РД и т.д.)
    equipment = Column(String(255))  # Оборудование для НК
    inspector_name = Column(String(255))  # ФИО инженера
    inspector_level = Column(String(50))  # Уровень инженера
    results = Column(JSONB)  # Результаты контроля
    defects = Column(JSONB)  # Обнаруженные дефекты
    conclusion = Column(Text)  # Заключение
    photos = Column(JSONB)  # Массив путей к фотографиям
    additional_data = Column(JSONB)  # Дополнительные данные (например, точки толщинометрии)
    performed_date = Column(DateTime(timezone=True))  # Дата выполнения
    created_at = Column(DateTime(timezone=True), server_default=func.now())
    updated_at = Column(DateTime(timezone=True), onupdate=func.now())

class UserEquipmentAccess(Base):
    """Доступ пользователей к оборудованию"""
    __tablename__ = "user_equipment_access"
    
    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    user_id = Column(UUID(as_uuid=True), ForeignKey("users.id"), nullable=False, index=True)
    equipment_id = Column(UUID(as_uuid=True), ForeignKey("equipment.id"), nullable=False, index=True)
    access_type = Column(String(50))  # READ, WRITE, FULL
    granted_by = Column(UUID(as_uuid=True), ForeignKey("users.id"), nullable=True)
    granted_at = Column(DateTime(timezone=True), server_default=func.now())

class VerificationEquipment(Base):
    """Оборудование для поверки"""
    __tablename__ = "verification_equipment"
    
    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    equipment_type = Column(String(100), nullable=False)  # Тип: ВИК, УЗК, ПВК, РК, МК и т.д.
    category = Column(String(100))  # Категория для группировки
    serial_number = Column(String(100), nullable=False, index=True)  # Серийный номер
    manufacturer = Column(String(255))  # Производитель
    model = Column(String(255))  # Модель
    verification_date = Column(Date)  # Дата поверки
    expiry_date = Column(Date)  # Дата окончания действия поверки
    verification_certificate_number = Column(String(100))  # Номер свидетельства о поверке
    verification_organization = Column(String(255))  # Организация, проводившая поверку
    scan_file_path = Column(String(500), nullable=True)  # Путь к скан-копии свидетельства
    scan_file_name = Column(String(255), nullable=True)
    scan_file_size = Column(Integer, nullable=True)
    scan_mime_type = Column(String(100), nullable=True)
    name = Column(String(255), nullable=True)
    inventory_number = Column(String(100), nullable=True)
    next_verification_date = Column(Date, nullable=True)
    notes = Column(Text, nullable=True)
    is_active = Column(Boolean, default=True, server_default='true')
    created_at = Column(DateTime(timezone=True), server_default=func.now())
    updated_at = Column(DateTime(timezone=True), onupdate=func.now())

class VerificationHistory(Base):
    """История поверки оборудования для поверки"""
    __tablename__ = "verification_history"

    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    verification_equipment_id = Column(UUID(as_uuid=True), ForeignKey("verification_equipment.id"), nullable=False, index=True)
    verification_date = Column(Date, nullable=True)
    next_verification_date = Column(Date, nullable=True)
    certificate_number = Column(String(100), nullable=True)
    verification_organization = Column(String(255), nullable=True)
    scan_file_path = Column(String(500), nullable=True)
    scan_file_name = Column(String(255), nullable=True)
    notes = Column(Text, nullable=True)
    created_by = Column(UUID(as_uuid=True), ForeignKey("users.id"), nullable=True)
    created_at = Column(DateTime(timezone=True), server_default=func.now())

class InspectionEquipment(Base):
    """Связь обследования с оборудованием для поверки (какие приборы использовались)"""
    __tablename__ = "inspection_equipment"

    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    inspection_id = Column(UUID(as_uuid=True), ForeignKey("inspections.id"), nullable=False, index=True)
    verification_equipment_id = Column(UUID(as_uuid=True), ForeignKey("verification_equipment.id"), nullable=False, index=True)


class AuditLog(Base):
    """Журнал аудита: кто, когда и какое действие выполнил над сущностью"""
    __tablename__ = "audit_log"

    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    created_at = Column(DateTime(timezone=True), server_default=func.now())
    user_id = Column(UUID(as_uuid=True), ForeignKey("users.id"), nullable=True, index=True)
    action = Column(String(50), nullable=False)  # CREATE, UPDATE, DELETE
    entity_type = Column(String(100), nullable=False)  # inspection, questionnaire, report, assignment, user, ...
    entity_id = Column(UUID(as_uuid=True), nullable=True, index=True)
    details = Column(JSONB, nullable=True)  # Краткое описание (имя сущности, что изменено)
    ip_address = Column(String(50), nullable=True)


class UserDevice(Base):
    """FCM токены устройств пользователей"""
    __tablename__ = "user_devices"

    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    user_id = Column(UUID(as_uuid=True), ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    fcm_token = Column(String(500), nullable=False, unique=True)
    platform = Column(String(20), default="android")
    is_active = Column(Boolean, default=True, server_default='true')
    created_at = Column(DateTime(timezone=True), server_default=func.now())
    updated_at = Column(DateTime(timezone=True), onupdate=func.now())


class DrawingTemplate(Base):
    """Шаблон чертежа оборудования (растровая схема с точками замера).
    Привязка — одна из двух (или обе пустые для универсального шаблона):
      * equipment_type_id — общий шаблон на тип (доступен всем единицам этого типа)
      * equipment_id      — индивидуальный шаблон конкретного экземпляра
    """
    __tablename__ = "drawing_templates"

    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    name = Column(String(255), nullable=False)
    description = Column(Text, nullable=True)
    category = Column(String(100), nullable=True, index=True)  # 'vessel', 'pipeline', 'ndt_scheme', и т.д.
    equipment_type_id = Column(UUID(as_uuid=True), ForeignKey("equipment_types.id", ondelete="SET NULL"), nullable=True, index=True)
    equipment_id = Column(UUID(as_uuid=True), ForeignKey("equipment.id", ondelete="SET NULL"), nullable=True, index=True)

    image_file_path = Column(String(500), nullable=False)
    image_width = Column(Integer, nullable=True)
    image_height = Column(Integer, nullable=True)
    mime_type = Column(String(100), nullable=True)
    file_size = Column(Integer, nullable=True)

    version = Column(Integer, nullable=False, default=1, server_default='1')
    is_active = Column(Boolean, default=True, server_default='true')
    created_by = Column(UUID(as_uuid=True), ForeignKey("users.id"), nullable=True)
    created_at = Column(DateTime(timezone=True), server_default=func.now())
    updated_at = Column(DateTime(timezone=True), server_default=func.now(), onupdate=func.now())


class DrawingTemplatePoint(Base):
    """Предопределённая точка замера на шаблоне чертежа.
    Координаты x_percent / y_percent — в процентах (0-100) от размеров изображения шаблона,
    чтобы отрисовка корректно работала на любом разрешении/устройстве.
    """
    __tablename__ = "drawing_template_points"

    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    template_id = Column(UUID(as_uuid=True), ForeignKey("drawing_templates.id", ondelete="CASCADE"), nullable=False, index=True)
    label = Column(String(50), nullable=False)  # 'T1', 'УЗК-3', etc.
    point_type = Column(String(30), nullable=False, default='thickness', server_default='thickness')
    x_percent = Column(Numeric(6, 3), nullable=False)  # 0.000 - 100.000
    y_percent = Column(Numeric(6, 3), nullable=False)
    expected_value = Column(Numeric(10, 3), nullable=True)  # например, проектная толщина
    notes = Column(Text, nullable=True)
    sort_order = Column(Integer, default=0, server_default='0')
    created_at = Column(DateTime(timezone=True), server_default=func.now())


class ReportSignature(Base):
    """Реестр подписей заключений (S3: юридическая значимость).

    На каждое подписание отчёта в PDF создаётся запись. `verification_token`
    попадает в QR-штамп и используется для публичной проверки подлинности.
    """
    __tablename__ = "report_signatures"

    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    report_id = Column(UUID(as_uuid=True), ForeignKey("reports.id", ondelete="CASCADE"), nullable=False, index=True)
    signer_user_id = Column(UUID(as_uuid=True), ForeignKey("users.id"), nullable=True)
    signer_name = Column(String(255), nullable=True)
    signer_role = Column(String(50), nullable=True)
    signed_at = Column(DateTime(timezone=True), server_default=func.now())
    content_sha256 = Column(String(64), nullable=False)
    signature_type = Column(String(20), nullable=False, default="internal", server_default="internal")
    signature_blob = Column(Text, nullable=True)  # base64, если PAdES подписано внешне
    verification_token = Column(String(64), unique=True, nullable=False, index=True)
    revoked_at = Column(DateTime(timezone=True), nullable=True)
    revoke_reason = Column(Text, nullable=True)


# Алиас для импорта в main.py
Opo = OPO
