package dev.openchatui.providers

import dev.openchatui.models.ChatStreamEvent
import dev.openchatui.models.ToolCallItem
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.toList

internal object ProviderTestSupport {
    suspend fun collect(flow: Flow<ChatStreamEvent>): List<ChatStreamEvent> = flow.toList()

    fun text(events: List<ChatStreamEvent>): String =
        events.filterIsInstance<ChatStreamEvent.TextDelta>().joinToString("") { it.delta }

    fun completedCalls(events: List<ChatStreamEvent>): List<ToolCallItem> =
        events.filterIsInstance<ChatStreamEvent.ToolCallCompleted>().map { it.item }

    fun chunks(data: ByteArray, size: Int): List<ByteArray> =
        (data.indices step size).map { start -> data.copyOfRange(start, minOf(start + size, data.size)) }
}
